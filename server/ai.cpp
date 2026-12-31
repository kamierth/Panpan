// RelayChat 轻聊 —— AI 分工文件
// 实现 server/ai.hpp 中的 ai::ready / ai::submit / ai::submitConfigured。
//
// 设计要点：
//   * 最多 2 并发、有限队列（16），提交非阻塞，失败返回 false 不回调，
//     成功后后台恰好回调一次。
//   * 通过 posix_spawnp 调用系统可执行程序 curl（无 shell），不依赖 libcurl。
//   * 密钥与请求正文经匿名管道传入 curl（/proc/self/fd/<n>），不落盘、
//     不出现在命令行；子进程环境中剔除各 AI 服务商的密钥变量。
//   * 密钥经严格校验，杜绝请求头注入（CR/LF 等控制字符被拒绝）。
//   * 内置端点固定，自定义端点限制为公网 HTTPS。
//   * 超时与输出上限、忽略 SIGPIPE、错误仅返回中文安全提示。

#include "ai.hpp"

#include <json/json.h>

#include <algorithm>
#include <atomic>
#include <cctype>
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
#include <regex>
#include <netdb.h>
#include <arpa/inet.h>
#include <utility>
#include <vector>

#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

extern char** environ;

namespace ai {
void validateBase(const std::string& provider, const std::string& base) {
  if (provider != "custom" && base.empty()) return;
  static const std::regex pattern(R"(^https://([a-zA-Z0-9-]+\.)+[a-zA-Z]{2,63}(/[a-zA-Z0-9_-][a-zA-Z0-9_.~-]*)*$)");
  if (provider!="custom" || base.size()>400 || !std::regex_match(base,pattern))
    throw std::invalid_argument("请填写 HTTPS 公网域名和 API 基础路径，不含参数或末尾斜杠");
}

bool supportsVision(const std::string& provider, const std::string& model) {
  auto lower = [](const std::string& s) {
    std::string r = s;
    std::transform(r.begin(), r.end(), r.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return r;
  };
  const std::string p = lower(provider);
  const std::string m = lower(model);

  if (p == "deepseek") {
    // 实测：deepseek-flash（默认）原生支持 image_url（prompt_tokens 含图像 token，红/蓝 64x64 均准确识别）；
    // deepseek-v4-pro 及历史纯文本模型会丢弃图像（prompt_tokens 仅文本）。
    if (m.empty() || m == "deepseek-flash" || m == "deepseek-v4-flash") return true;
    return false;
  }
  if (p == "gemini" || p == "doubao" || p == "custom") return true;
  if (p == "openai") {
    if (m.empty()) return true;
    static const char* kTokens[] = {
        "gpt-4o", "gpt-4.1", "gpt-5", "o1", "o3", "o4", "vision", "gpt-4-turbo"};
    for (const char* t : kTokens) {
      if (m.find(t) != std::string::npos) return true;
    }
    return false;
  }
  return false;
}

namespace {
// Pin one public address for this request, without following redirects or proxies.
std::string resolvePublic(const std::string& base) {
  const auto host=base.substr(8,base.find('/',8)-8);
  addrinfo hint{}, *addresses=nullptr;
  hint.ai_family=AF_INET;
  hint.ai_socktype=SOCK_STREAM;
  if (getaddrinfo(host.c_str(),nullptr,&hint,&addresses)) return {};
  std::string result;
  for(auto* it=addresses;it;it=it->ai_next) {
    auto ip=reinterpret_cast<sockaddr_in*>(it->ai_addr)->sin_addr;
    const auto n=ntohl(ip.s_addr), a=n>>24, b=(n>>16)&255;
    if (!a || a==10 || a==127 || a>=224 || (a==100 && b>=64 && b<=127)
        || (a==169 && b==254) || (a==172 && b>=16 && b<=31)
        || (a==192 && (b==0 || b==168 || b==88)) || (a==198 && (b==18 || b==19))
        || (n>>8)==0xc63364 || (n>>8)==0xcb0071) continue;
    char buf[INET_ADDRSTRLEN];
    if (inet_ntop(AF_INET,&ip,buf,sizeof(buf))) {result=host+":443:"+buf;break;}
  }
  freeaddrinfo(addresses);
  return result;
}

constexpr int kWorkers = 2;                     // 最多并发
constexpr std::size_t kMaxQueue = 16;           // 有限队列
constexpr std::size_t kMaxOutput = 1u << 22;    // 单次输出上限 4 MiB
constexpr int kTimeoutSec = 120;                // curl 总超时（秒）
constexpr int kConnectTimeoutSec = 20;          // 连接超时（秒）
constexpr int kCancelPollMs = 100;              // 取消轮询间隔（毫秒）

// ---------- provider 白名单与端点 ----------

// 固定 https 端点，仅允许这三个 provider，任何其他值返回 nullptr。
const char* endpointFor(const std::string& provider) {
  if (provider == "deepseek") return "https://api.deepseek.com/chat/completions";
  if (provider == "openai") return "https://api.openai.com/v1/chat/completions";
  if (provider == "doubao") return "https://ark.cn-beijing.volces.com/api/v3/chat/completions";
  if (provider == "gemini")
    return "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions";
  return nullptr;
}

// 各 provider 的默认模型（Config.model 为空时使用）。
std::string defaultModel(const std::string& provider) {
  if (provider == "deepseek") return "deepseek-flash";
  if (provider == "openai") return "gpt-5.4-mini";
  if (provider == "gemini") return "gemini-helium";
  return "";
}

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

// 请求头注入防护：密钥将进入 "Authorization: Bearer <key>" 头，
// 必须不含 CR/LF 及任何控制字符，否则拒绝（不泄漏、不发送）。
bool safeHeaderValue(const std::string& s) {
  for (unsigned char c : s) {
    if (c == '\r' || c == '\n' || c == '\0' || c < 0x20) return false;
  }
  return true;
}

// 传给 curl 子进程的环境：剔除各 AI 服务商的密钥变量（密钥仅经管道进入请求头）。
bool isKeyEnvVar(const char* var) {
  static const char* kKeys[] = {
      "DEEPSEEK_API_KEY=", "OPENAI_API_KEY=", "GEMINI_API_KEY=", "GOOGLE_API_KEY=", "HUOSHAN_API_KEY=", "ARK_API_KEY="};
  for (const char* p : kKeys) {
    if (std::strncmp(var, p, std::strlen(p)) == 0) return true;
  }
  return false;
}

char** childEnviron() {
  static std::vector<std::string> storage;
  static std::vector<char*> ptrs;
  static std::once_flag once;
  std::call_once(once, [] {
    for (char** e = environ; e && *e; ++e) {
      const char* var = *e;
      if (var && isKeyEnvVar(var)) continue;
      storage.emplace_back(var ? var : "");
    }
    ptrs.reserve(storage.size() + 1);
    for (std::string& s : storage) ptrs.push_back(s.data());
    ptrs.push_back(nullptr);
  });
  return ptrs.data();
}

// 根据 provider + effort 在请求体中写入思考/推理强度相关字段。
// 聊天软件默认使用快速模式（effort 为空、"default" 或 "none"）：
//   deepseek —— 关闭 thinking；
//   doubao（火山方舟：豆包/Kimi/GLM）—— 关闭 thinking；
//   gemini —— reasoning_effort = "low"（Flash/Pro 均安全且明显更快）；
//   openai —— 仅对 gpt-5 / o1 / o3 / o4 推理模型设 reasoning_effort = "low"；
//   custom —— 若指向火山方舟端点则关闭 thinking，其余未知端点保持兼容不强行传参。
void applyEffort(Json::Value& root, const Config& cfg) {
  auto lower = [](const std::string& s) {
    std::string r = s;
    std::transform(r.begin(), r.end(), r.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return r;
  };
  const std::string e = (cfg.effort.empty() || cfg.effort == "default") ? "none" : cfg.effort;
  const std::string m = lower(cfg.model);

  if (cfg.provider == "deepseek") {
    Json::Value thinking(Json::objectValue);
    if (e == "none") {
      thinking["type"] = "disabled";
    } else {
      thinking["type"] = "enabled";
      root["reasoning_effort"] = e;
    }
    root["thinking"] = std::move(thinking);
  } else if (cfg.provider == "doubao") {
    Json::Value thinking(Json::objectValue);
    thinking["type"] = (e == "none") ? "disabled" : "enabled";
    root["thinking"] = std::move(thinking);
  } else if (cfg.provider == "gemini") {
    root["reasoning_effort"] = (e == "none") ? "low" : ((e == "max") ? "high" : e);
  } else if (cfg.provider == "openai") {
    if (e == "none") {
      if (m.rfind("gpt-5", 0) == 0 || m.rfind("o1", 0) == 0 ||
          m.rfind("o3", 0) == 0 || m.rfind("o4", 0) == 0) {
        root["reasoning_effort"] = "low";
      }
    } else {
      root["reasoning_effort"] = (e == "max") ? "high" : e;
    }
  } else if (cfg.provider == "custom") {
    if (cfg.baseUrl == "https://ark.cn-beijing.volces.com/api/v3" && e == "none") {
      Json::Value thinking(Json::objectValue);
      thinking["type"] = "disabled";
      root["thinking"] = std::move(thinking);
    }
  }
}

std::string buildBody(const Config& cfg, const std::vector<Message>& msgs, bool stream) {
  Json::Value root(Json::objectValue);
  root["model"] = cfg.model;
  root["stream"] = stream;

  Json::Value messages(Json::arrayValue);
  for (const Message& m : msgs) {
    Json::Value item(Json::objectValue);
    item["role"] = m.role;
    if (m.imageDataUrls.empty()) {
      item["content"] = m.content;
    } else {
      Json::Value content(Json::arrayValue);
      Json::Value text(Json::objectValue);
      text["type"] = "text";
      text["text"] = m.content;
      content.append(std::move(text));
      for (const std::string& url : m.imageDataUrls) {
        Json::Value img(Json::objectValue);
        img["type"] = "image_url";
        Json::Value inner(Json::objectValue);
        inner["url"] = url;
        img["image_url"] = std::move(inner);
        content.append(std::move(img));
      }
      item["content"] = std::move(content);
    }
    messages.append(std::move(item));
  }
  root["messages"] = std::move(messages);

  applyEffort(root, cfg);
  if (cfg.probe && (cfg.provider=="doubao" || cfg.provider=="custom")) {
    root["max_tokens"]=64;
    if (cfg.provider=="doubao" || cfg.baseUrl=="https://ark.cn-beijing.volces.com/api/v3") root["thinking"]["type"]="disabled";
  }

  Json::StreamWriterBuilder builder;
  builder["emitUTF8"] = true;
  builder["indentation"] = "";
  builder["commentStyle"] = "None";
  return Json::writeString(builder, root);
}

// Only classify provider errors, never search the assistant's answer.
std::string imageError(const Json::Value& error) {
  std::string detail=error.isString()?error.asString():error.toStyledString();
  std::transform(detail.begin(),detail.end(),detail.begin(),
                 [](unsigned char c){ return static_cast<char>(std::tolower(c)); });
  auto has=[&](const char* term){return detail.find(term)!=std::string::npos;};
  if (has("timeout") || has("timed out")) return "图片识别超时，请重试";
  if (has("context_length") || has("context window")) return "上下文过长，请压缩记忆后重试";
  if (has("too large") || has("dimension") || has("resolution") || has("pixel") || has("image size"))
    return "图片尺寸或大小超出模型限制，请裁剪或缩小图片后重试";
  if (has("does not support image") || has("not support image") || has("images are not supported")
      || has("vision not supported") || has("does not support vision") || has("does not support multimodal"))
    return "当前模型不支持图片识别，请切换视觉模型";
  if(has("image") || has("base64")) return "服务商无法处理该图片，请尝试裁剪或转换为 PNG、JPEG 后重试";
  return "图片请求失败，请检查模型配置、额度或稍后重试";
}

std::pair<bool, std::string> parseResponse(const std::string& body, bool hasImages) {
  Json::CharReaderBuilder builder;
  builder["collectComments"] = false;
  std::unique_ptr<Json::CharReader> reader(builder.newCharReader());

  Json::Value root;
  std::string errs;
  if (!reader->parse(body.data(), body.data() + body.size(), &root, &errs)) {
    return {false, "AI 响应解析失败，请稍后重试。"};
  }
  if (root.isObject() && !root["error"].isNull()) {
    if (hasImages) return {false,imageError(root["error"])};
    return {false, "AI 服务返回错误，请稍后重试。"};
  }
  const Json::Value& choices = root["choices"];
  if (choices.isArray() && !choices.empty()) {
    const Json::Value& message = choices[0]["message"];
    const Json::Value& content = message["content"];
    if (content.isString() && !content.asString().empty()) {
      std::string text = content.asString();
      // finish_reason == "length"：模型因 max_tokens/长度限制提前截断，附加提示而非静默丢字。
      if (choices[0].get("finish_reason", "").asString() == "length")
        text += "\n\n（回复因长度限制被截断）";
      return {true, std::move(text)};
    }
  }
  return {false, "AI 未返回有效内容，请稍后重试。"};
}

// 执行一次真实请求。返回 (是否成功, 回答或中文安全提示)。
std::pair<bool, std::string> callProvider(const Config& cfg,
                                          const std::vector<Message>& msgs,
                                          const Delta& delta,
                                          const std::shared_ptr<std::atomic_bool>& cancel) {
  std::string customUrl, pinned;
  const char* endpoint = endpointFor(cfg.provider);
  if (cfg.provider=="custom") {
    customUrl=cfg.baseUrl+"/chat/completions";
    if (customUrl!=endpointFor("doubao")) {
      pinned=resolvePublic(cfg.baseUrl);
      if (pinned.empty()) return {false,"无法解析自定义服务商的公网地址"};
    }
    endpoint=customUrl.c_str();
  }
  if (!endpoint) return {false, "未识别的 AI 服务商，暂时无法回答。"};
  if (cfg.key.empty()) return {false, "未配置 AI 密钥，暂时无法回答。"};
  if (!safeHeaderValue(cfg.key)) return {false, "AI 密钥格式无效，暂时无法回答。"};

  Config resolved = cfg;
  if (resolved.model.empty()) resolved.model = defaultModel(resolved.provider);

  bool hasImages = false;
  for (const Message& m : msgs) {
    if (!m.imageDataUrls.empty()) { hasImages = true; break; }
  }

  std::string body = buildBody(resolved, msgs, bool(delta));
  std::string header = "Authorization: Bearer ";
  header += resolved.key;

  int hdr[2] = {-1, -1};   // 请求头（含密钥）管道
  int out[2] = {-1, -1};   // 响应输出管道
  int bodyFd = -1;         // 请求正文：memfd 或管道写端
  int bodyReadFd = -1;     // 子进程经 /proc/self/fd/<bodyReadFd> 读取
  bool bodyIsPipe = false;
  posix_spawn_file_actions_t fa;
  bool faInit = false;
  pid_t pid = -1;

  auto closeAll = [&]() {
    for (int fd : {hdr[0], hdr[1], out[0], out[1]}) {
      if (fd >= 0) ::close(fd);
    }
    if (bodyFd >= 0) ::close(bodyFd);
    if (bodyReadFd >= 0 && bodyReadFd != bodyFd) ::close(bodyReadFd);
    if (faInit) posix_spawn_file_actions_destroy(&fa);
  };

  // 请求正文优先用匿名 memfd（无 64 KiB 管道缓冲上限，适合多轮大正文），
  // 失败回退到管道；密钥与正文始终在内存中，绝不落盘。
  bodyFd = ::memfd_create("relay_ai_body", MFD_CLOEXEC);
  if (bodyFd >= 0) {
    // 去掉 CLOEXEC，使 curl 子进程能经 /proc/self/fd/<bodyFd> 读取该 fd。
    int fl = ::fcntl(bodyFd, F_GETFD);
    if (fl >= 0) ::fcntl(bodyFd, F_SETFD, fl & ~FD_CLOEXEC);
    bodyReadFd = bodyFd;
  } else {
    int p[2] = {-1, -1};
    if (::pipe(p) != 0) {
      closeAll();
      return {false, "AI 服务启动失败，请稍后重试。"};
    }
    bodyFd = p[1];
    bodyReadFd = p[0];
    bodyIsPipe = true;
  }

  if (::pipe(hdr) != 0 || ::pipe(out) != 0) {
    closeAll();
    return {false, "AI 服务启动失败，请稍后重试。"};
  }

  if (posix_spawn_file_actions_init(&fa) != 0) {
    closeAll();
    return {false, "AI 服务启动失败，请稍后重试。"};
  }
  faInit = true;

  // 子进程：stdout -> 输出管道；stderr -> /dev/null；关闭输入写端。
  // 读端（hdr[0]、bodyReadFd）保留在子进程中，curl 通过 /proc/self/fd/<n> 读取。
  posix_spawn_file_actions_adddup2(&fa, out[1], STDOUT_FILENO);
  posix_spawn_file_actions_addclose(&fa, out[1]);
  posix_spawn_file_actions_addclose(&fa, out[0]);
  posix_spawn_file_actions_addopen(&fa, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
  posix_spawn_file_actions_addclose(&fa, hdr[1]);
  if (bodyIsPipe) posix_spawn_file_actions_addclose(&fa, bodyFd);

  // 先写入请求头再关闭写端；头很小（仅含密钥），远小于管道缓冲。
  if (static_cast<int>(header.size()) > fcntl(hdr[1], F_GETPIPE_SZ) ||
      !writeAll(hdr[1], header.data(), header.size())) {
    closeAll();
    return {false, "AI 请求发送失败，请稍后重试。"};
  }
  ::close(hdr[1]);
  hdr[1] = -1;

  // 写入正文：memfd 无大小上限；管道回退仍受缓冲上限约束。
  if (bodyIsPipe) {
    if (static_cast<int>(body.size()) > fcntl(bodyFd, F_GETPIPE_SZ) ||
        !writeAll(bodyFd, body.data(), body.size())) {
      closeAll();
      return {false, "AI 请求发送失败，请稍后重试。"};
    }
    ::close(bodyFd);
    bodyFd = -1;
  } else {
    if (!writeAll(bodyFd, body.data(), body.size())) {
      closeAll();
      return {false, "AI 请求发送失败，请稍后重试。"};
    }
    ::lseek(bodyFd, 0, SEEK_SET);
  }

  std::string hdrArg = "@/proc/self/fd/" + std::to_string(hdr[0]);
  std::string bodArg = "@/proc/self/fd/" + std::to_string(bodyReadFd);

  std::vector<std::string> argStore;
  argStore.reserve(18);
  argStore.push_back("curl");
  argStore.push_back("-q");
  if (delta) argStore.push_back("--no-buffer");
  // 去掉 -f：让 curl 输出 HTTP 错误 JSON 体，便于 识别错误类型；
  // 错误正文只会被解析成友好中文提示，绝不回传原始内容。
  argStore.push_back("-sS");
  argStore.push_back("-m");
  argStore.push_back(std::to_string(kTimeoutSec));
  argStore.push_back("--connect-timeout");
  argStore.push_back(std::to_string(kConnectTimeoutSec));
  argStore.push_back("-H");
  argStore.push_back("Content-Type: application/json");
  argStore.push_back("-H");
  argStore.push_back(hdrArg);
  argStore.push_back("--data-binary");
  argStore.push_back(bodArg);
  argStore.push_back(endpoint);
  if (!pinned.empty())
    argStore.insert(argStore.begin()+2,{"--globoff","--noproxy","*","--resolve",pinned,"--proto","=https"});
  std::vector<char*> argv;
  argv.reserve(argStore.size() + 1);
  for (std::string& s : argStore) argv.push_back(s.data());
  argv.push_back(nullptr);

  int rc = posix_spawnp(&pid, "curl", &fa, nullptr, argv.data(), childEnviron());
  posix_spawn_file_actions_destroy(&fa);
  faInit = false;

  ::close(hdr[0]);
  hdr[0] = -1;
  ::close(bodyReadFd);
  bodyReadFd = -1;
  bodyFd = -1;
  ::close(out[1]);
  out[1] = -1;

  if (rc != 0) {
    ::close(out[0]);
    out[0] = -1;
    return {false, "AI 服务启动失败，请稍后重试。"};
  }

  // 读取响应，限制大小。
  std::string response;
  bool overLimit = false;
  // Only parse complete SSE lines. Transport reads can split JSON and UTF-8.
  std::size_t start = 0, scan = 0;
  std::string answer, error;
  bool sse = false, finished = false, limited = false;
  auto consume = [&](std::string line) {
    if (!line.starts_with("data:") || !error.empty()) return;
    sse = true;
    line.erase(0,5);
    line.erase(0,line.find_first_not_of(" \t"));
    line.erase(line.find_last_not_of(" \t\r")+1);
    if (line.empty()) return;
    if (line == "[DONE]") { finished = true; return; }
    try {
      Json::Value event;
      std::string errs;
      std::unique_ptr<Json::CharReader> reader(Json::CharReaderBuilder().newCharReader());
      if (!reader->parse(line.data(), line.data()+line.size(), &event, &errs) || !event.isObject()) {
        error = "AI 流式响应格式异常";
        return;
      }
      if (!event["error"].isNull()) {
        error = hasImages ? imageError(event["error"]) : "AI 服务返回错误，请稍后重试。";
        return;
      }
      const auto& choices = event["choices"];
      if (!choices.isArray() || choices.empty()) return;
      const auto& choice = choices[0];
      const auto& text = choice["delta"]["content"];
      if (text.isString() && !text.asString().empty()) {
        auto part = text.asString();
        answer += part;
        try { delta(part); } catch (...) {}  // 单次回调异常不影响后续流式
      }
      const auto& reason = choice["finish_reason"];
      if (reason.isString() && !reason.asString().empty()) {
        finished = true;
        limited = reason.asString() == "length";
      }
    } catch (...) { error = "AI 流式响应处理失败"; }
  };

  bool canceled = false;
  char buf[8192];
  for (;;) {
    if (cancel && cancel->load()) { canceled = true; break; }
    pollfd pfd{};
    pfd.fd = out[0];
    pfd.events = POLLIN;
    int pr = ::poll(&pfd, 1, kCancelPollMs);
    if (pr < 0) {
      if (errno == EINTR) continue;
      break;  // poll 出错
    }
    if (pr == 0) continue;  // 超时：重新检查取消标志
    if (pfd.revents & POLLNVAL) break;
    if (!(pfd.revents & (POLLIN | POLLHUP | POLLERR))) continue;
    ssize_t n = ::read(out[0], buf, sizeof(buf));
    if (n > 0) {
      response.append(buf, static_cast<std::size_t>(n));
      if (response.size() > kMaxOutput) { overLimit = true; break; }
      if (delta) {
        for (; scan < response.size(); ++scan) {
          if (response[scan] != '\n') continue;
          consume(response.substr(start, scan-start));
          start = scan+1;
        }
      }
      continue;
    }
    if (n == 0) break;            // EOF
    if (errno == EINTR) continue; // 被信号打断
    break;                        // 读错误
  }

  if (canceled) {
    ::kill(pid, SIGKILL);
    ::close(out[0]);
    out[0] = -1;
    int status = 0;
    while (::waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    return {false, "已取消"};
  }

  if (overLimit) {
    ::kill(pid, SIGKILL);
    ::close(out[0]);
    out[0] = -1;
    int status = 0;
    while (::waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    return {false, "AI 返回内容过长，请稍后重试。"};
  }

  ::close(out[0]);
  out[0] = -1;

  int status = 0;
  while (::waitpid(pid, &status, 0) < 0 && errno == EINTR) {}

  if (WIFEXITED(status)) {
    int code = WEXITSTATUS(status);
    if (code == 0 && delta && start < response.size()) consume(response.substr(start));
    if (code == 0 && sse) {
      if (!error.empty()) return {false, error};
      if (!finished) return {false, "AI 回复中断，请重新提问"};
      if (answer.empty()) return {false, "AI 未返回有效内容，请稍后重试。"};
      if (limited) answer += "\n\n（回复因长度限制被截断）";
      return {true, std::move(answer)};
    }
    if (code == 0) return parseResponse(response,hasImages);
    if (code == 28) return {false, "AI 请求超时，请稍后重试。"};
    return {false, "AI 服务暂时不可用，请稍后重试。"};
  }
  return {false, "AI 服务异常中断，请稍后重试。"};
}

// ---------- 后台队列与工作线程 ----------

struct Job {
  Config config;
  std::vector<Message> messages;
  std::function<void(bool, std::string)> done;
  Delta delta{};
  std::shared_ptr<std::atomic_bool> cancel{};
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

      // 排队期间取消：出队即丢弃，不发起请求，仍恰好回调一次。
      if (job.cancel && job.cancel->load()) {
        if (job.done) {
          try { job.done(false, "已取消"); } catch (...) {}
        }
        continue;
      }

      std::pair<bool, std::string> result;
      try {
        result = callProvider(job.config, job.messages, job.delta, job.cancel);
      } catch (...) {
        result = {false, "AI 服务异常，请稍后重试。"};
      }
      // 单次回调异常不影响工作线程与后续请求。
      if (job.done) {
        try { job.done(result.first, result.second); } catch (...) {}
      }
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

  Config cfg;
  cfg.provider = "deepseek";
  const char* key = std::getenv("DEEPSEEK_API_KEY");
  cfg.key = (key && *key) ? key : "";
  const char* model = std::getenv("DEEPSEEK_MODEL");
  cfg.model = (model && *model) ? model : "deepseek-flash";
  cfg.effort = "default";

  std::vector<Message> msgs;
  msgs.push_back(Message{"system", std::move(prompt)});
  msgs.push_back(Message{"user", std::move(text)});

  Job job{std::move(cfg), std::move(msgs), std::move(done)};
  return engine().push(std::move(job));
}

bool submitConfigured(Config config, std::string prompt, std::string text,
                      std::function<void(bool, std::string)> done) {
  if (!done) return false;
  if (config.key.empty()) return false;
  if (!safeHeaderValue(config.key)) return false;
  if (config.provider=="custom") validateBase(config.provider,config.baseUrl);
  else if (!endpointFor(config.provider)) return false;
  if (!curlAvailable()) return false;

  std::vector<Message> msgs;
  msgs.push_back(Message{"system", std::move(prompt)});
  msgs.push_back(Message{"user", std::move(text)});

  Job job{std::move(config), std::move(msgs), std::move(done)};
  return engine().push(std::move(job));
}

bool submitMessages(std::vector<Message> messages,
                    std::function<void(bool, std::string)> done,
                    Delta delta,
                    std::shared_ptr<std::atomic_bool> cancel) {
  if (!done) return false;
  if (cancel && cancel->load()) return false;
  if (!ready()) return false;

  Config cfg;
  cfg.provider = "deepseek";
  const char* key = std::getenv("DEEPSEEK_API_KEY");
  cfg.key = (key && *key) ? key : "";
  const char* model = std::getenv("DEEPSEEK_MODEL");
  cfg.model = (model && *model) ? model : "deepseek-flash";
  cfg.effort = "default";

  Job job{std::move(cfg), std::move(messages), std::move(done), std::move(delta),
          std::move(cancel)};
  return engine().push(std::move(job));
}

bool submitConfiguredMessages(Config config, std::vector<Message> messages,
                              std::function<void(bool, std::string)> done,
                              Delta delta,
                              std::shared_ptr<std::atomic_bool> cancel) {
  if (!done) return false;
  if (cancel && cancel->load()) return false;
  if (config.key.empty()) return false;
  if (!safeHeaderValue(config.key)) return false;
  if (config.provider=="custom") validateBase(config.provider,config.baseUrl);
  else if (!endpointFor(config.provider)) return false;
  if (!curlAvailable()) return false;

  Job job{std::move(config), std::move(messages), std::move(done), std::move(delta),
          std::move(cancel)};
  return engine().push(std::move(job));
}

} // namespace ai
