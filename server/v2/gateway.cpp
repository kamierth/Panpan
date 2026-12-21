// RelayChat 轻聊 V2 —— gateway 分工
//
// 本文件与根 CMakeLists.txt 属于 gateway 分工，独立注册 /v2/ws，保持 /ws 不变。
// 依赖并行模块 accounts（server/v2/accounts.{h,cpp}）与 chat（server/v2/chat.{h,cpp}），
// 仅按签名调用，不实现业务：
//
//   namespace relay {
//     void initAccounts(sqlite3*);
//     Json::Value accounts(sqlite3*, const std::string& uid, const Json::Value& req);
//     void initChat(sqlite3*);
//     Json::Value chat(sqlite3*, const std::string& uid, const Json::Value& req,
//                      std::vector<std::string>& recipients);
//   }
//
// 并发与生命周期设计：
//   - gateway 独占一个后台串行工作线程，所有 accounts/chat 调用与 sqlite3* 操作只在此线程
//     执行，绝不另开线程访问 DB。
//   - 请求经「有界队列」入队，队满直接回 busy 错误，不阻塞 Drogon 的 IO 线程。
//   - 在线身份（uid -> 连接集合）仅存内存、绑定当前连接，断线即清除。
//   - send 提交成功后由工作线程按 recipients 推送 {type:"message"}，按连接去重。

#include <drogon/drogon.h>
#include <drogon/WebSocketController.h>
#include <json/json.h>
#include <sqlite3.h>

#include "accounts.h"
#include "chat.h"

#include <atomic>
#include <condition_variable>
#include <cstdlib>
#include <deque>
#include <iostream>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <string>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace {

// ---- 常量 ----
constexpr std::size_t kMaxFrameBytes = 64 * 1024;  // 单帧上限
constexpr std::size_t kQueueCapacity = 8192;       // 有界队列容量
constexpr int kIdMaxLen = 64;

// ---- 基础工具 ----

// 返回 UTF-8 码点个数；非法 UTF-8 返回 -1。
int utf8Len(const std::string& s) {
    int n = 0;
    const std::size_t len = s.size();
    std::size_t i = 0;
    while (i < len) {
        const unsigned char c = static_cast<unsigned char>(s[i]);
        if (c < 0x80) {
            i += 1;
        } else if ((c & 0xE0) == 0xC0) {
            if (i + 1 >= len || (static_cast<unsigned char>(s[i + 1]) & 0xC0) != 0x80 || c < 0xC2)
                return -1;
            i += 2;
        } else if ((c & 0xF0) == 0xE0) {
            if (i + 2 >= len)
                return -1;
            const unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
            const unsigned char c2 = static_cast<unsigned char>(s[i + 2]);
            if ((c1 & 0xC0) != 0x80 || (c2 & 0xC0) != 0x80)
                return -1;
            if (c == 0xE0 && c1 < 0xA0)
                return -1;
            if (c == 0xED && c1 >= 0xA0)
                return -1;
            i += 3;
        } else if ((c & 0xF8) == 0xF0) {
            if (i + 3 >= len)
                return -1;
            const unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
            const unsigned char c2 = static_cast<unsigned char>(s[i + 2]);
            const unsigned char c3 = static_cast<unsigned char>(s[i + 3]);
            if ((c1 & 0xC0) != 0x80 || (c2 & 0xC0) != 0x80 || (c3 & 0xC0) != 0x80)
                return -1;
            if (c == 0xF0 && c1 < 0x90)
                return -1;
            if (c == 0xF4 && c1 >= 0x90)
                return -1;
            i += 4;
        } else {
            return -1;
        }
        ++n;
    }
    return n;
}

std::string jsonStr(const Json::Value& v) {
    Json::StreamWriterBuilder b;
    b["indentation"] = "";
    b["emitUTF8"] = true;
    std::ostringstream os;
    std::unique_ptr<Json::StreamWriter> w(b.newStreamWriter());
    w->write(v, &os);
    return os.str();
}

void sendJson(const drogon::WebSocketConnectionPtr& c, const Json::Value& v) {
    if (c && c->connected())
        c->send(jsonStr(v));
}

void sendError(const drogon::WebSocketConnectionPtr& c, const std::string& id,
               const std::string& op, const std::string& message) {
    Json::Value v;
    v["type"] = "error";
    v["id"] = id;
    v["op"] = op;
    v["message"] = message;
    sendJson(c, v);
}

void sendOk(const drogon::WebSocketConnectionPtr& c, const std::string& id,
            const std::string& op, const Json::Value& data) {
    Json::Value v;
    v["type"] = "ok";
    v["id"] = id;
    v["op"] = op;
    v["data"] = data;
    sendJson(c, v);
}

void execSql(sqlite3* db, const char* sql) {
    char* err = nullptr;
    if (sqlite3_exec(db, sql, nullptr, nullptr, &err) != SQLITE_OK) {
        std::string msg = err ? err : "unknown";
        sqlite3_free(err);
        throw std::runtime_error(msg);
    }
}

// ---- 在线身份注册表（uid -> 连接集合，仅内存）----
class OnlineRegistry {
public:
    void add(const std::string& uid, const drogon::WebSocketConnectionPtr& c) {
        std::lock_guard<std::mutex> lk(m_);
        byUid_[uid].insert(c);
    }

    void remove(const std::string& uid, const drogon::WebSocketConnectionPtr& c) {
        std::lock_guard<std::mutex> lk(m_);
        auto it = byUid_.find(uid);
        if (it == byUid_.end())
            return;
        it->second.erase(c);
        if (it->second.empty())
            byUid_.erase(it);
    }

    // 收集若干 uid 的全部在线连接，按连接去重。
    std::vector<drogon::WebSocketConnectionPtr> collect(
        const std::vector<std::string>& uids) {
        std::vector<drogon::WebSocketConnectionPtr> out;
        std::lock_guard<std::mutex> lk(m_);
        std::unordered_set<const void*> seen;
        for (const auto& u : uids) {
            auto it = byUid_.find(u);
            if (it == byUid_.end())
                continue;
            for (const auto& c : it->second) {
                if (seen.insert(c.get()).second)
                    out.push_back(c);
            }
        }
        return out;
    }

private:
    std::mutex m_;
    std::unordered_map<std::string, std::unordered_set<drogon::WebSocketConnectionPtr>>
        byUid_;
};

// ---- 任务与有界队列 ----
struct Task {
    drogon::WebSocketConnectionPtr conn;
    std::string id;
    std::string op;
    Json::Value req;
};

class TaskQueue {
public:
    explicit TaskQueue(std::size_t cap) : cap_(cap) {}

    bool tryPush(Task t) {
        std::lock_guard<std::mutex> lk(m_);
        if (q_.size() >= cap_)
            return false;
        q_.push_back(std::move(t));
        cv_.notify_one();
        return true;
    }

    // 阻塞取任务；stop 后先排空剩余任务，再返回 false。
    bool pop(Task& out) {
        std::unique_lock<std::mutex> lk(m_);
        cv_.wait(lk, [this] { return !q_.empty() || stop_; });
        if (q_.empty())
            return false;
        out = std::move(q_.front());
        q_.pop_front();
        return true;
    }

    void stop() {
        std::lock_guard<std::mutex> lk(m_);
        stop_ = true;
        cv_.notify_all();
    }

private:
    std::size_t cap_;
    bool stop_ = false;
    std::deque<Task> q_;
    std::mutex m_;
    std::condition_variable cv_;
};

// ---- 每连接会话状态（身份由工作线程写入、断开线程读取，内部加锁）----
struct Session {
    std::mutex m;
    std::string uid;

    std::string uidLocked() {
        std::lock_guard<std::mutex> lk(m);
        return uid;
    }
    void setUid(const std::string& u) {
        std::lock_guard<std::mutex> lk(m);
        uid = u;
    }
};

// ---- gateway 运行时单例：独占 DB 与串行工作线程 ----
class Gateway {
public:
    TaskQueue queue{kQueueCapacity};
    OnlineRegistry online;
    sqlite3* db = nullptr;
    std::thread worker;
    std::once_flag initFlag;
    std::atomic<bool> running{false};

    static Gateway& get() {
        static Gateway g;
        return g;
    }

    // 首个连接到来时启动：打开 DB、WAL + 外键、初始化各模块、拉起工作线程。
    void ensureStarted() {
        std::call_once(initFlag, [this] { start(); });
    }

    ~Gateway() {
        running.store(false);
        queue.stop();
        if (worker.joinable())
            worker.join();
        if (db) {
            sqlite3_close(db);
            db = nullptr;
        }
    }

private:
    void start() {
        const char* path = std::getenv("RELAY_DB");
        const std::string dbPath = (path && *path) ? path : "relaychat.sqlite3";
        if (sqlite3_open(dbPath.c_str(), &db) != SQLITE_OK) {
            std::cerr << "[v2 gateway] 无法打开数据库 " << dbPath << ": "
                      << (db ? sqlite3_errmsg(db) : "unknown") << std::endl;
            if (db) {
                sqlite3_close(db);
                db = nullptr;
            }
            return;
        }
        try {
            execSql(db, "PRAGMA journal_mode=WAL;");
            execSql(db, "PRAGMA foreign_keys=ON;");
            relay::initAccounts(db);
            relay::initChat(db);
        } catch (const std::exception& e) {
            std::cerr << "[v2 gateway] 数据库初始化失败: " << e.what() << std::endl;
            sqlite3_close(db);
            db = nullptr;
            return;
        }
        running.store(true);
        worker = std::thread([this] {
            Task t;
            while (queue.pop(t)) {
                if (db)
                    process(t);
                else
                    sendError(t.conn, t.id, t.op, "数据库不可用");
            }
        });
    }

    void process(const Task& t) {
        auto sess = t.conn->getContext<Session>();
        std::string uid = sess ? sess->uidLocked() : std::string();

        const std::string& op = t.op;
        const bool accountOp =
            op == "register" || op == "login" || op == "profile" || op == "user";
        const bool chatOp =
            op == "create" || op == "join" || op == "group" || op == "list" ||
            op == "send" || op == "history";
        if (!accountOp && !chatOp) {
            sendError(t.conn, t.id, op, "未知操作");
            return;
        }
        // 仅 register/login 允许未登录；其余操作须已绑定身份。
        if (op != "register" && op != "login" && uid.empty()) {
            sendError(t.conn, t.id, op, "请先登录");
            return;
        }

        try {
            Json::Value data;
            std::vector<std::string> recipients;
            if (accountOp)
                data = relay::accounts(db, uid, t.req);
            else
                data = relay::chat(db, uid, t.req, recipients);

            // 登录/注册成功后从 data.user.uid 绑定身份到当前连接。
            if ((op == "register" || op == "login") && sess &&
                data.isMember("user") && data["user"].isMember("uid") &&
                data["user"]["uid"].isString()) {
                const std::string newUid = data["user"]["uid"].asString();
                const std::string oldUid = sess->uidLocked();
                if (oldUid != newUid) {
                    if (!oldUid.empty())
                        online.remove(oldUid, t.conn);
                    sess->setUid(newUid);
                }
                online.add(newUid, t.conn);
            }

            sendOk(t.conn, t.id, op, data);

            // send 提交成功后分发消息推送，含发件人，按连接去重。
            if (op == "send" && data.isMember("message"))
                broadcast(data["message"], recipients);
        } catch (const std::invalid_argument& e) {
            // 业务错误：可直接展示的中文信息。
            sendError(t.conn, t.id, op, e.what());
        } catch (...) {
            // 其他异常：对外只显示通用错误。
            sendError(t.conn, t.id, op, "服务器内部错误");
        }
    }

    void broadcast(const Json::Value& message,
                   const std::vector<std::string>& recipients) {
        if (recipients.empty())
            return;
        Json::Value ev;
        ev["type"] = "message";
        ev["message"] = message;
        const std::string payload = jsonStr(ev);
        auto targets = online.collect(recipients);
        for (auto& c : targets)
            if (c && c->connected())
                c->send(payload);
    }
};

}  // namespace

// ---- /v2/ws 控制器 ----
class V2GatewayController
    : public drogon::WebSocketController<V2GatewayController> {
public:
    void handleNewMessage(const drogon::WebSocketConnectionPtr& conn,
                          std::string&& message,
                          const drogon::WebSocketMessageType& type) override {
        if (type != drogon::WebSocketMessageType::Text)
            return;  // 忽略二进制与控制帧

        if (message.size() > kMaxFrameBytes) {
            sendError(conn, "", "", "消息过大");
            conn->forceClose();
            return;
        }

        Json::Value root;
        Json::CharReaderBuilder rb;
        std::string errs;
        std::unique_ptr<Json::CharReader> reader(rb.newCharReader());
        if (!reader->parse(message.data(), message.data() + message.size(), &root,
                           &errs) ||
            !root.isObject()) {
            sendError(conn, "", "", "无效的 JSON");
            return;
        }

        if (!root.isMember("id") || !root["id"].isString()) {
            sendError(conn, "", "", "请求缺少 id");
            return;
        }
        const std::string id = root["id"].asString();
        const int idLen = utf8Len(id);
        if (idLen < 1 || idLen > kIdMaxLen) {
            sendError(conn, "", "", "id 需为 1-64 字符");
            return;
        }

        if (!root.isMember("op") || !root["op"].isString()) {
            sendError(conn, id, "", "请求缺少 op");
            return;
        }
        const std::string op = root["op"].asString();
        if (op.empty()) {
            sendError(conn, id, "", "op 不能为空");
            return;
        }

        Task t{conn, id, op, root};
        if (!Gateway::get().queue.tryPush(std::move(t)))
            sendError(conn, id, op, "服务器繁忙，请稍后重试");
    }

    void handleNewConnection(const drogon::HttpRequestPtr& req,
                             const drogon::WebSocketConnectionPtr& conn) override {
        // 限本机同源：拒绝跨源网页连接；无 Origin 的本地客户端（QWebSocket）放行。
        const auto& origin = req->getHeader("origin");
        if (!origin.empty() && origin != "http://127.0.0.1:8090" &&
            origin != "http://localhost:8090") {
            conn->forceClose();
            return;
        }
        Gateway::get().ensureStarted();
        conn->setContext(std::make_shared<Session>());
    }

    void handleConnectionClosed(const drogon::WebSocketConnectionPtr& conn) override {
        auto sess = conn->getContext<Session>();
        if (!sess)
            return;
        const std::string uid = sess->uidLocked();
        if (!uid.empty())
            Gateway::get().online.remove(uid, conn);
    }

    WS_PATH_LIST_BEGIN
    WS_PATH_ADD("/v2/ws");
    WS_PATH_LIST_END
};
