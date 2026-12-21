// RelayChat 轻聊 —— AI 分工文件
// 仅实现 server/ai.hpp 中的 ai::ready / ai::submit。
//
// 设计要点（对应 PROTOCOL.md 的 ai 分工）：
//   * 最多 2 并发、有限队列（16），submit 非阻塞，失败返回 false 不回调，
//     成功后后台恰好回调一次。
//   * 真实 DeepSeek Chat Completions（https://api.deepseek.com/chat/completions）。
//   * 模型取环境变量 DEEPSEEK_MODEL，缺省 deepseek-flash。
//   * 不依赖 libcurl：通过 posix_spawnp 调用系统可执行程序 curl（无 shell）。
//   * 密钥 DEEPSEEK_API_KEY 与请求正文经匿名管道传入 curl（/proc/self/fd/<n>），
//     不落盘、不出现在命令行；子进程环境中剔除 DEEPSEEK_API_KEY。
//   * 超时与输出上限、忽略 SIGPIPE、错误仅返回中文安全提示。

#include "ai.hpp"

#include <json/json.h>

#include <cerrno>
#include <csignal>
#include <cstdlib>
#include <cstring>
#include <condition_variable>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

extern char** environ;

namespace ai {
namespace {

constexpr int kWorkers = 2;                     // 最多并发
constexpr std::size_t kMaxQueue = 16;           // 有限队列
constexpr std::size_t kMaxOutput = 1u << 20;    // 单次输出上限 1 MiB
constexpr int kTimeoutSec = 120;                // curl 总超时（秒）
constexpr int kConnectTimeoutSec = 20;          // 连接超时（秒）

const char* kEndpoint = "https://api.deepseek.com/chat/completions";

// ---------- 基础工具 ----------

bool writeAll(int fd, const char* data, std::size_t len) {
  std::size_t off = 0;
  while (off < len) {
    ssize_t n = ::write(fd, data + off, len - off);
    if (n < 0) {
      if (errno == EINTR) continue;
      return false;
    }
    off += static_cast<std::size_t>(n);
  }
  return true;
}

// 检查 PATH 中是否存在可执行的 curl（结果缓存）。
bool curlAvailable() {
  static bool result = false;
  static std::once_flag once;
  std::call_once(once, [] {
    const char* path = std::getenv("PATH");
    if (!path) return;
    std::string p(path);
    std::size_t start = 0;
    while (start <= p.size()) {
      std::size_t end = p.find(':', start);
      std::string dir =
          p.substr(start, end == std::string::npos ? std::string::npos : end - start);
      if (!dir.empty()) {
        std::string cand = dir + "/curl";
        if (::access(cand.c_str(), X_OK) == 0) {
          result = true;
          return;
        }
      }
      if (end == std::string::npos) break;
      start = end + 1;
    }
  });
  return result;
}

// 传给 curl 子进程的环境：剔除 DEEPSEEK_API_KEY（密钥仅经管道进入请求头）。
char** childEnviron() {
  static std::vector<std::string> storage;
  static std::vector<char*> ptrs;
  static std::once_flag once;
  std::call_once(once, [] {
    for (char** e = environ; e && *e; ++e) {
      const char* var = *e;
      if (var && std::strncmp(var, "DEEPSEEK_API_KEY=", 17) == 0) continue;
      storage.emplace_back(var ? var : "");
    }
    ptrs.reserve(storage.size() + 1);
    for (std::string& s : storage) ptrs.push_back(s.data());
    ptrs.push_back(nullptr);
  });
  return ptrs.data();
}

std::string buildBody(const std::string& model, const std::string& prompt,
                      const std::string& text) {
  Json::Value root(Json::objectValue);
  root["model"] = model;
  root["stream"] = false;

  Json::Value messages(Json::arrayValue);
  Json::Value sys(Json::objectValue);
  sys["role"] = "system";
  sys["content"] = prompt;
  messages.append(std::move(sys));
  Json::Value usr(Json::objectValue);
  usr["role"] = "user";
  usr["content"] = text;
  messages.append(std::move(usr));
  root["messages"] = std::move(messages);

  Json::StreamWriterBuilder builder;
  builder["indentation"] = "";
  builder["commentStyle"] = "None";
  return Json::writeString(builder, root);
}

std::pair<bool, std::string> parseResponse(const std::string& body) {
  Json::CharReaderBuilder builder;
  builder["collectComments"] = false;
  std::unique_ptr<Json::CharReader> reader(builder.newCharReader());

  Json::Value root;
  std::string errs;
  if (!reader->parse(body.data(), body.data() + body.size(), &root, &errs)) {
    return {false, "AI 响应解析失败，请稍后重试。"};
  }
  if (root.isObject() && root.isMember("error")) {
    return {false, "AI 服务返回错误，请稍后重试。"};
  }
  const Json::Value& choices = root["choices"];
  if (choices.isArray() && !choices.empty()) {
    const Json::Value& content = choices[0]["message"]["content"];
    if (content.isString() && !content.asString().empty()) {
      return {true, content.asString()};
    }
  }
  return {false, "AI 未返回有效内容，请稍后重试。"};
}

// 执行一次真实请求。返回 (是否成功, 回答或中文安全提示)。
std::pair<bool, std::string> callDeepSeek(const std::string& prompt,
                                          const std::string& text) {
  const char* key = std::getenv("DEEPSEEK_API_KEY");
  if (!key || !*key) return {false, "未配置 AI 密钥，暂时无法回答。"};

  const char* model = std::getenv("DEEPSEEK_MODEL");
  std::string modelStr = (model && *model) ? std::string(model) : "deepseek-flash";

  std::string body = buildBody(modelStr, prompt, text);
  std::string header = "Authorization: Bearer ";
  header += key;

  int hdr[2] = {-1, -1};   // 请求头（含密钥）管道
  int bod[2] = {-1, -1};   // 请求正文管道
  int out[2] = {-1, -1};   // 响应输出管道
  posix_spawn_file_actions_t fa;
  bool faInit = false;
  pid_t pid = -1;

  auto closeAll = [&]() {
    for (int fd : {hdr[0], hdr[1], bod[0], bod[1], out[0], out[1]}) {
      if (fd >= 0) ::close(fd);
    }
    if (faInit) posix_spawn_file_actions_destroy(&fa);
  };

  if (::pipe(hdr) != 0 || ::pipe(bod) != 0 || ::pipe(out) != 0) {
    closeAll();
    return {false, "AI 服务启动失败，请稍后重试。"};
  }

  if (posix_spawn_file_actions_init(&fa) != 0) {
    closeAll();
    return {false, "AI 服务启动失败，请稍后重试。"};
  }
  faInit = true;

  // 子进程：stdout -> 输出管道；stderr -> /dev/null；关闭两个输入管道的写端。
  // 输入管道的读端保留在子进程中，curl 通过 /proc/self/fd/<n> 读取。
  posix_spawn_file_actions_adddup2(&fa, out[1], STDOUT_FILENO);
  posix_spawn_file_actions_addclose(&fa, out[1]);
  posix_spawn_file_actions_addclose(&fa, out[0]);
  posix_spawn_file_actions_addopen(&fa, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
  posix_spawn_file_actions_addclose(&fa, hdr[1]);
  posix_spawn_file_actions_addclose(&fa, bod[1]);

  // 先写入请求头与正文再关闭写端；两者远小于管道缓冲，不会阻塞。
  if (!writeAll(hdr[1], header.data(), header.size()) ||
      !writeAll(bod[1], body.data(), body.size())) {
    closeAll();
    return {false, "AI 请求发送失败，请稍后重试。"};
  }
  ::close(hdr[1]);
  hdr[1] = -1;
  ::close(bod[1]);
  bod[1] = -1;

  std::string hdrArg = "@/proc/self/fd/" + std::to_string(hdr[0]);
  std::string bodArg = "@/proc/self/fd/" + std::to_string(bod[0]);

  std::vector<std::string> argStore = {
      "curl", "-q", "-sSf", "-m", std::to_string(kTimeoutSec),
      "--connect-timeout", std::to_string(kConnectTimeoutSec),
      "-H", "Content-Type: application/json",
      "-H", hdrArg,
      "--data-binary", bodArg,
      kEndpoint};
  std::vector<char*> argv;
  argv.reserve(argStore.size() + 1);
  for (std::string& s : argStore) argv.push_back(s.data());
  argv.push_back(nullptr);

  int rc = posix_spawnp(&pid, "curl", &fa, nullptr, argv.data(), childEnviron());
  posix_spawn_file_actions_destroy(&fa);
  faInit = false;

  ::close(hdr[0]);
  hdr[0] = -1;
  ::close(bod[0]);
  bod[0] = -1;
  ::close(out[1]);
  out[1] = -1;

  if (rc != 0) {
    ::close(out[0]);
    out[0] = -1;
    return {false, "AI 服务启动失败，请稍后重试。"};
  }

  // 读取响应，限制大小。
  std::string response;
  char buf[8192];
  for (;;) {
    ssize_t n = ::read(out[0], buf, sizeof(buf));
    if (n > 0) {
      response.append(buf, static_cast<std::size_t>(n));
      if (response.size() > kMaxOutput) {
        ::kill(pid, SIGKILL);
        ::close(out[0]);
        out[0] = -1;
        int status = 0;
        while (::waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
        return {false, "AI 返回内容过长，请稍后重试。"};
      }
      continue;
    }
    if (n == 0) break;            // EOF
    if (errno == EINTR) continue; // 被信号打断
    break;                        // 读错误
  }
  ::close(out[0]);
  out[0] = -1;

  int status = 0;
  while (::waitpid(pid, &status, 0) < 0 && errno == EINTR) {}

  if (WIFEXITED(status)) {
    int code = WEXITSTATUS(status);
    if (code == 0) return parseResponse(response);
    if (code == 28) return {false, "AI 请求超时，请稍后重试。"};
    return {false, "AI 服务暂时不可用，请稍后重试。"};
  }
  return {false, "AI 服务异常中断，请稍后重试。"};
}

// ---------- 后台队列与工作线程 ----------

struct Job {
  std::string prompt;
  std::string text;
  std::function<void(bool, std::string)> done;
};

class Engine {
 public:
  Engine() : stopping_(false) {
    std::signal(SIGPIPE, SIG_IGN);
    for (int i = 0; i < kWorkers; ++i) {
      workers_.emplace_back([this] { run(); });
    }
  }

  ~Engine() {
    {
      std::lock_guard<std::mutex> lk(mu_);
      stopping_ = true;
    }
    cv_.notify_all();
    for (std::thread& t : workers_) {
      if (t.joinable()) t.join();
    }
  }

  bool push(Job job) {
    {
      std::lock_guard<std::mutex> lk(mu_);
      if (stopping_ || queue_.size() >= kMaxQueue) return false;
      queue_.push_back(std::move(job));
    }
    cv_.notify_one();
    return true;
  }

 private:
  void run() {
    for (;;) {
      Job job;
      {
        std::unique_lock<std::mutex> lk(mu_);
        cv_.wait(lk, [this] { return stopping_ || !queue_.empty(); });
        if (stopping_ && queue_.empty()) return;
        job = std::move(queue_.front());
        queue_.pop_front();
      }

      std::pair<bool, std::string> result;
      try {
        result = callDeepSeek(job.prompt, job.text);
      } catch (...) {
        result = {false, "AI 服务异常，请稍后重试。"};
      }
      if (job.done) job.done(result.first, result.second);
    }
  }

  std::mutex mu_;
  std::condition_variable cv_;
  std::deque<Job> queue_;
  std::vector<std::thread> workers_;
  bool stopping_;
};

Engine& engine() {
  static Engine e;
  return e;
}

} // namespace

bool ready() {
  const char* key = std::getenv("DEEPSEEK_API_KEY");
  if (!key || !*key) return false;
  return curlAvailable();
}

bool submit(std::string prompt, std::string text,
            std::function<void(bool, std::string)> done) {
  if (!done) return false;
  if (!ready()) return false;
  Job job{std::move(prompt), std::move(text), std::move(done)};
  return engine().push(std::move(job));
}

} // namespace ai
