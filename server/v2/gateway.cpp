#include "security.h"
// RelayChat 轻聊 V2/V3 —— gateway 分工
//
// 本文件与根 CMakeLists.txt 属于 gateway 分工，注册 /v2/ws。
// 依赖并行模块 accounts（server/v2/accounts.{h,cpp}）、chat（server/v2/chat.{h,cpp}）、
// files（server/v2/files.{h,cpp}）、bots（server/v2/bots.{h,cpp}），仅按签名调用，不实现业务：
//
//   namespace relay {
//     void initAccounts(sqlite3*);
//     Json::Value accounts(sqlite3*, const std::string& uid, const Json::Value& req);
//     void initChat(sqlite3*);
//     Json::Value chat(sqlite3*, const std::string& uid, const Json::Value& req,
//                      std::vector<std::string>& recipients);
//     void initFiles(sqlite3*);
//     Json::Value files(sqlite3*, const std::string& uid, const Json::Value& req,
//                       std::vector<std::string>& recipients);
//     void initBots(sqlite3*);
//     Json::Value bots(sqlite3*, const std::string& uid, const Json::Value& req,
//                      std::vector<std::string>& recipients);
//     Json::Value botReply(sqlite3*, const std::string& uid, const Json::Value& req,
//                          const std::string& answer, std::vector<std::string>& recipients);
//   }
//
// AI 依赖 server/ai.hpp 的 ai::submit；其回调在 ai 后台线程触发，gateway 仅把回调
// 转成任务经同一有界队列回到独占 DB 工作线程，再调用 relay::botReply，绝不跨线程访问 sqlite3*。
//
// 并发与生命周期设计：
//   - gateway 独占一个后台串行工作线程，所有 accounts/chat/files/bots 调用与 sqlite3* 操作
//     只在此线程执行，绝不另开线程访问 DB。
//   - 请求经「有界队列」入队，队满直接回 busy 错误，不阻塞 Drogon 的 IO 线程。
//   - 在线身份（uid -> 连接集合）仅存内存、绑定当前连接，断线即清除。
//   - send / finishFile / askBot 提交成功后由工作线程按 recipients 推送 {type:"message"}，
//     按连接去重。

#include <drogon/drogon.h>
#include <drogon/WebSocketController.h>
#include <json/json.h>
#include <sqlite3.h>

#include "../ai.hpp"
#include "accounts.h"
#include "bots.h"
#include "configs.h"
#include "chat.h"
#include "files.h"
#include "memory.h"

#include "recovery.h"
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdlib>
#include <deque>
#include <functional>
#include <iostream>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <string>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <utility>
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

bool isDigits(const std::string& s) {
    if (s.empty()) return false;
    for (char c : s)
        if (c < '0' || c > '9') return false;
    return true;
}

sqlite3_int64 parseId(const std::string& s) {
    if (!isDigits(s)) throw std::invalid_argument("参数格式错误");
    try {
        return std::stoll(s);
    } catch (...) {
        throw std::invalid_argument("参数格式错误");
    }
}

// 去两端空白：ASCII 空白 + 全角空格 U+3000（UTF-8 E3 80 80）。
std::string trim(const std::string& s) {
    std::size_t b = 0, e = s.size();
    auto asciiWs = [](unsigned char c) {
        return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f';
    };
    bool changed = true;
    while (changed) {
        changed = false;
        while (b < e && asciiWs(static_cast<unsigned char>(s[b]))) { ++b; changed = true; }
        while (e > b && asciiWs(static_cast<unsigned char>(s[e - 1]))) { --e; changed = true; }
        if (e - b >= 3 && static_cast<unsigned char>(s[b]) == 0xE3 &&
            static_cast<unsigned char>(s[b + 1]) == 0x80 &&
            static_cast<unsigned char>(s[b + 2]) == 0x80) {
            b += 3; changed = true;
        }
        if (e - b >= 3 && static_cast<unsigned char>(s[e - 3]) == 0xE3 &&
            static_cast<unsigned char>(s[e - 2]) == 0x80 &&
            static_cast<unsigned char>(s[e - 1]) == 0x80) {
            e -= 3; changed = true;
        }
    }
    return s.substr(b, e - b);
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
    v["serverTime"] = static_cast<Json::Int64>(std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::system_clock::now().time_since_epoch()).count());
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

    // 判断某 uid 是否至少有一个在线连接。
    bool isOnline(const std::string& uid) {
        std::lock_guard<std::mutex> lk(m_);
        auto it = byUid_.find(uid);
        return it != byUid_.end() && !it->second.empty();
    }

private:
    std::mutex m_;
    std::unordered_map<std::string, std::unordered_set<drogon::WebSocketConnectionPtr>>
        byUid_;
};

// ---- 任务与有界队列 ----
// 两种任务共用一条队列，保证 AI 回调与客户端请求在同一个 DB 工作线程上串行处理。
struct Task {
    enum class Kind { Request, BotReply, Compact } kind = Kind::Request;

    // Request 字段：
    drogon::WebSocketConnectionPtr conn;
    std::string id;
    std::string op;
    Json::Value req;

    // BotReply 字段（AI 回调回到工作线程后使用）：
    std::function<void()> cancelStream;
    std::uint64_t epoch=0;
    std::string botUid;   // 提问发起方 uid
    bool botOk = false;   // AI 是否成功
    std::string answer;   // 成功为回答/摘要文本，失败为中文安全提示

    // Compact 字段（记忆压缩回调回到工作线程后使用）：
    std::int64_t gid = 0;
    std::int64_t bid = 0;
    std::int64_t untilMid = 0;   // 成功后写入 summarized_until_mid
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

    // Only drain adjacent sends already waiting. Never delay an isolated message.
    std::vector<Task> takeSends(Task& first) {
        std::vector<Task> batch;
        std::lock_guard<std::mutex> lk(m_);
        if (q_.empty() || q_.front().op != "send") return batch;
        batch.push_back(std::move(first));
        while (batch.size()<32 && !q_.empty() && q_.front().op=="send") {
            batch.push_back(std::move(q_.front()));
            q_.pop_front();
        }
        return batch;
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
    std::unordered_map<std::int64_t,std::uint64_t> recallEpoch;
    std::atomic<bool> running{false};
    struct Audience {
        std::mutex mutex;
        std::vector<std::string> users;
    };
    struct Generation {
        std::string asker,owner;
        std::shared_ptr<std::atomic_bool> stopped;
        std::shared_ptr<std::string> partial;
        Json::Value info;
        std::shared_ptr<Audience> audience;
        bool recalled=false;
    };
    // Owned by the DB worker. Only the atomic cancellation flag crosses threads.
    std::unordered_map<std::string,Generation> generating;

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
    // 记忆压缩并发防护：key 为 "gid:bid"。读写主要发生在工作线程，
    // 但队列满时 endCompaction 会从 AI 回调线程调用，故加锁。
    std::mutex compMu_;
    std::unordered_set<std::string> compacting_;

    static std::string compKey(std::int64_t gid, std::int64_t bid) {
        return std::to_string(gid) + ":" + std::to_string(bid);
    }

    bool isCompacting(std::int64_t gid, std::int64_t bid) {
        std::lock_guard<std::mutex> lk(compMu_);
        return compacting_.count(compKey(gid, bid)) != 0;
    }

    bool beginCompaction(std::int64_t gid, std::int64_t bid) {
        std::lock_guard<std::mutex> lk(compMu_);
        return compacting_.insert(compKey(gid, bid)).second;
    }

    void endCompaction(std::int64_t gid, std::int64_t bid) {
        std::lock_guard<std::mutex> lk(compMu_);
        compacting_.erase(compKey(gid, bid));
    }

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
            if (!security::testing) {
                auto key = security::secret("chat.key");
                if (sqlite3_key(db, key.data(), static_cast<int>(key.size())) != SQLITE_OK)
                    throw std::runtime_error("SQLCipher initialization failed");
            }
            execSql(db, "PRAGMA journal_mode=WAL;");
            execSql(db, "PRAGMA foreign_keys=ON;");
            relay::initAccounts(db);
            relay::initRecovery(db);
            relay::initChat(db);
            relay::initFiles(db);
            relay::initBots(db);
            relay::initMemory(db);
            relay::initConfigs(db);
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
                if (!db) {
                    if (t.kind == Task::Kind::Request)
                        sendError(t.conn, t.id, t.op, "数据库不可用");
                    continue;
                }
                if (t.kind == Task::Kind::BotReply)
                    processBotReply(t);
                else if (t.kind == Task::Kind::Compact)
                    processCompact(t);
                else if (t.op=="send") {
                    auto batch=queue.takeSends(t);
                    if (batch.empty()) process(t);
                    else processSends(batch);
                } else
                    process(t);
            }
        });
    }

    void processSends(const std::vector<Task>& batch) {
        struct Result {
            Json::Value data;
            std::vector<std::string> recipients;
            std::string error;
        };
        std::vector<Result> results(batch.size());
        try {
            execSql(db,"BEGIN IMMEDIATE");
            for (size_t i=0; i<batch.size(); ++i) {
                const auto& t=batch[i];
                auto& r=results[i];
                auto sess=t.conn->getContext<Session>();
                auto uid=sess ? sess->uidLocked() : std::string();
                if (uid.empty()) { r.error="请先登录"; continue; }
                try {
                    relay::Delivery receipt(db,uid,t.req);
                    if(receipt.duplicate(r.data))continue;
                    r.data=relay::chat(db,uid,t.req,r.recipients);
                    receipt.commit(r.data);
                } catch (const std::invalid_argument& e) {
                    r.error=e.what();
                }
            }
            execSql(db,"COMMIT");
        } catch (...) {
            sqlite3_exec(db,"ROLLBACK",nullptr,nullptr,nullptr);
            for (auto& r:results) r.error="服务器内部错误";
        }
        for (size_t i=0; i<batch.size(); ++i) {
            const auto& t=batch[i];
            const auto& r=results[i];
            if (!r.error.empty()) sendError(t.conn,t.id,t.op,r.error);
            else {
                sendOk(t.conn,t.id,t.op,r.data);
                if(!r.recipients.empty())broadcast(r.data["message"],r.recipients);
            }
        }
    }

    void process(const Task& t) {
        auto sess = t.conn->getContext<Session>();
        std::string uid = sess ? sess->uidLocked() : std::string();

        const std::string& op = t.op;
        const bool accountOp =
            op == "resume" || op == "logout" || op == "register" || op == "login" || op == "profile" || op == "user";
        const bool chatOp =
            op == "kickMember" || op == "leaveGroup" || op == "dissolveGroup" ||
            op == "create" || op == "renameGroup" || op == "groupAvatar" ||
            op == "ackGroupAlert" || op == "join" || op == "group" || op == "list" ||
            op == "hideSession" || op == "restoreSession" ||
            op == "send" || op == "markRead" || op == "history" || op == "searchMessages" || op == "recall" || op == "findGroup";
        const bool fileOp =
            op == "beginFile" || op == "partFile" || op == "finishFile" ||
            op == "readFile";
        const bool botOp =
            op == "bots" || op == "addBot" || op == "removeBot" || op == "askBot" ||
            op == "createPrivateBot" || op == "botAvatar" || op == "renameBot" || op == "deletePrivateBot";
        const bool configOp = op == "testConfig" || op == "configs" || op == "saveConfig" || op == "deleteConfig";
        const bool memoryOp = op == "botMemory" || op == "clearBotMemory" || op == "compactBot";
        const bool presenceOp = op == "presence" || op == "stopBot";
        if (!configOp && !accountOp && !chatOp && !fileOp && !botOp && !memoryOp && !presenceOp) {
            sendError(t.conn, t.id, op, "未知操作");
            return;
        }
        // 仅 register/login 允许未登录；其余操作须已绑定身份。
        if (op != "register" && op != "login" && op != "resume" && uid.empty()) {
            sendError(t.conn, t.id, op, "请先登录");
            return;
        }

        try {
            if(op=="logout"){
                relay::revokeSession(db,uid,t.req.get("token","").asString());
                online.remove(uid,t.conn);
                sess->setUid("");
                sendOk(t.conn,t.id,op,Json::Value(Json::objectValue));
                return;
            }
            if (op == "stopBot") {
                auto it=generating.find(t.req.get("questionMid","").asString());
                if(it==generating.end() || (it->second.owner!=uid && it->second.asker!=uid))
                    throw std::invalid_argument("回复已结束或不能停止他人的回复");
                it->second.stopped->store(true);
                sendOk(t.conn,t.id,op,Json::Value(Json::objectValue));
                return;
            }
            if (op == "presence") {
                Json::Value data;
                data["online"] = online.isOnline(t.req.get("uid", "").asString());
                sendOk(t.conn, t.id, "presence", data);
                return;
            }
            if (op == "testConfig") {
                ai::Config cfg;
                auto cid = t.req.get("cid","").asString();
                auto provider = t.req.get("provider","").asString();
                auto key = t.req.get("key","").asString();
                auto base=t.req.get("baseUrl","").asString();
                ai::validateBase(provider,base);
                if (!cid.empty()) {
                    cfg = relay::getConfig(db,uid,cid);
                    if ((cfg.provider != provider || cfg.baseUrl != base) && key.empty())
                        throw std::invalid_argument("切换服务商需要新密钥");
                }
                if (!key.empty()) cfg.key = key;
                cfg.provider = provider;
                cfg.baseUrl = base;
                cfg.probe = true;
                cfg.model = t.req.get("model","").asString();
                cfg.effort = t.req.get("effort","default").asString();
                if (cfg.model.empty() || cfg.model.size()>128 || cfg.effort.size()>16 ||
                    cfg.key.empty() || cfg.key.size()>4096)
                    throw std::invalid_argument("请检查模型和 API Key");
                auto done = [conn=t.conn,id=t.id](bool ok,std::string) {
                    if (!conn->connected()) return;
                    if (ok) sendOk(conn,id,"testConfig",Json::Value(Json::objectValue));
                    else sendError(conn,id,"testConfig","测试失败，请检查密钥、模型权限或网络");
                };
                if (!ai::submitConfigured(std::move(cfg),"Reply only OK.","Ping",done))
                    throw std::invalid_argument("无法测试，请检查服务商或稍后重试");
                return;
            }
            if (op == "compactBot") { handleCompactBot(t, uid); return; }
            Json::Value data;
            std::vector<std::string> recipients;
            if (op == "addBot" || op == "createPrivateBot") {
                auto cid = t.req.get("cid","").asString();
                if (!cid.empty()) relay::getConfig(db,uid,cid);
            }
            std::string removedBotDisplay;
            if (op == "removeBot")
                removedBotDisplay = botDisplayName(t.req);
            relay::Delivery receipt(db,uid,t.req);
            if(receipt.duplicate(data)){
                sendOk(t.conn,t.id,op,data);
                return;
            }
            if(op=="resume"){
                auto token=t.req.get("token","").asString();
                data["user"]=relay::getUser(db,relay::resumeSession(db,token));
                data["token"]=token;
            }
            else if (configOp)
                data = relay::configs(db,uid,t.req);
            else if (accountOp)
                data = relay::accounts(db, uid, t.req);
            else if (chatOp)
                data = relay::chat(db, uid, t.req, recipients);
            else if (fileOp)
                data = relay::files(db, uid, t.req, recipients);
            else if (op == "botMemory" || op == "clearBotMemory") {
                auto gid = parseId(t.req.get("gid","").asString());
                auto bid = parseId(t.req.get("bid","").asString());
                data = relay::memory(db, uid, t.req, isCompacting(gid, bid));
            }
            else
                data = relay::bots(db, uid, t.req, recipients);

            // 登录/注册成功后从 data.user.uid 绑定身份到当前连接。
            if ((op == "register" || op == "login" || op=="resume") && sess &&
                data.isMember("user") && data["user"].isMember("uid") &&
                data["user"]["uid"].isString()) {
                const std::string newUid = data["user"]["uid"].asString();
                if(op!="resume" && t.req.get("rememberSession",false).asBool())
                    data["token"]=relay::issueSession(db,newUid);
                const std::string oldUid = sess->uidLocked();
                if (oldUid != newUid) {
                    if (!oldUid.empty())
                        online.remove(oldUid, t.conn);
                    sess->setUid(newUid);
                }
                online.add(newUid, t.conn);
            }

            // askBot 特殊处理：提取 prompt 交给 AI、下发前剥离、先广播提问。
            if (op == "askBot") {
                handleAskBot(t, uid, data, recipients,receipt);
                return;
            }

            receipt.commit(data);
            if(op=="kickMember" || op=="leaveGroup" || op=="dissolveGroup"){
                const auto gid=data["gid"].asString();
                for(auto& [mid,g]:generating){
                    if(g.info["gid"]!=gid)continue;
                    std::lock_guard<std::mutex> lock(g.audience->mutex);
                    for(const auto& u:data["removed"]){
                        auto victim=u.asString();
                        std::erase(g.audience->users,victim);
                        if(victim==g.asker || op=="dissolveGroup"){
                            g.recalled=true;
                            g.stopped->store(true);
                        }
                    }
                }
                auto event=data;
                event.removeMember("_notice");
                event["type"]="membershipChanged";
                event["action"]=op;
                for(auto& c:online.collect(recipients))sendJson(c,event);
                // Only remaining members should receive a chat message.
                for(const auto& u:data["removed"]) std::erase(recipients,u.asString());
            }
            if (op=="history") {
                if(t.req["kind"]=="group"){
                    auto& active=data["generations"]=Json::Value(Json::arrayValue);
                    for(const auto& [mid,g]:generating)
                        if(g.info["gid"]==t.req["target"] && (uid==g.owner||uid==g.asker)) active.append(g.info);
                }
            }
            if(op=="recall"){
                auto mid=t.req["mid"].asString();
                auto it=generating.find(mid);
                if(it!=generating.end()) it->second.stopped->store(true);
                if(it!=generating.end()) it->second.recalled=true;
                if(data.isMember("gid")) ++recallEpoch[parseId(data["gid"].asString())];
                auto event=data;
                event["type"]="recalled";
                for(auto& c:online.collect(recipients))sendJson(c,event);
                // Only remaining members should receive a chat message.
                for(const auto& u:data["removed"]) std::erase(recipients,u.asString());
            }
            if (op == "profile") {
                sqlite3_stmt* q = nullptr;
                const char* sql = "SELECT uid FROM group_members WHERE gid IN (SELECT gid FROM group_members WHERE uid=?1) "
                    "UNION SELECT target FROM messages WHERE kind='dm' AND sender=?1 "
                    "UNION SELECT sender FROM messages WHERE kind='dm' AND target=?1 UNION SELECT ?1";
                if (sqlite3_prepare_v2(db,sql,-1,&q,nullptr)==SQLITE_OK) {
                    sqlite3_bind_int64(q,1,std::stoll(uid));
                    while(sqlite3_step(q)==SQLITE_ROW)
                        recipients.push_back(std::to_string(sqlite3_column_int64(q,0)));
                    sqlite3_finalize(q);
                    Json::Value ev;
                    ev["type"]="profileChanged";
                    ev["user"]=data["user"];
                    for(auto& c:online.collect(recipients)) if(c && c->connected()) sendJson(c,ev);
                }
            }
            Json::Value notice;
            std::vector<std::string> noticeRecipients;
            // removeBot 成功后写入持久化群系统消息并广播（带被移除 AI 名字编号）。
            if (op == "removeBot") {
                const std::string ownerName =
                    relay::getUser(db, uid).get("name", "").asString();
                notice = relay::addGroupSystemNotice(
                    db, parseId(t.req.get("gid", "").asString()),
                    "「" + ownerName + "」移除了 AI「" + removedBotDisplay + "」",
                    noticeRecipients);
            }

            if (data.isObject() && data.isMember("_notice")) {
                notice = data["_notice"];
                noticeRecipients = recipients;
                data.removeMember("_notice");
            }
            if (op == "renameGroup" || op == "groupAvatar" ||
                op == "botAvatar" || op == "renameBot" || op == "join" || op == "addBot" || op == "removeBot") {
                std::vector<std::string> groupRecipients;
                Json::Value lookup;
                lookup["op"] = "group";
                lookup["gid"] = t.req["gid"];
                auto info = relay::chat(db, uid, lookup, groupRecipients);
                for (const auto& user : info["members"])
                    groupRecipients.push_back(user["uid"].asString());
                Json::Value change;
                change["type"] = "groupChanged";
                change["gid"] = lookup["gid"];
                auto payload = jsonStr(change);
                for (auto& c : online.collect(groupRecipients))
                    if (c && c != t.conn && c->connected()) c->send(payload);
            }
            if (op=="readFile" && t.req["binary"].isBool() && t.req["binary"].asBool()) {
                t.conn->send(relay::fileBlockFrame(t.id,data), drogon::WebSocketMessageType::Binary);
                return;
            }
            sendOk(t.conn, t.id, op, data);

            if (!notice.isNull())
                broadcast(notice, noticeRecipients);

            // clearBotMemory 成功后广播 botMemoryChanged 给在线群成员。
            if (op == "clearBotMemory")
                broadcastMemoryChanged(t.req["gid"].asString(), t.req["bid"].asString());

            // send / finishFile 提交成功后分发消息推送，含发件人，按连接去重。
            if ((op == "send" || op == "finishFile") && data.isMember("message"))
                broadcast(data["message"], recipients);
        } catch (const std::invalid_argument& e) {
            // 业务错误：可直接展示的中文信息。
            sendError(t.conn, t.id, op, e.what());
        } catch (...) {
            // 其他异常：对外只显示通用错误。
            sendError(t.conn, t.id, op, "服务器内部错误");
        }
    }

    // askBot：bots 返回 {message,prompt,botName,botAvatar,cid,owner,imageFid}，
    // prompt/cid/owner/imageFid 禁止下发；imageFid 触发多模态视觉（先校验再广播）。
    void handleAskBot(const Task& t, const std::string& uid, const Json::Value& data,
                      const std::vector<std::string>& recipients,relay::Delivery& receipt) {
        const std::string prompt = data.isMember("prompt") && data["prompt"].isString()
                                       ? data["prompt"].asString()
                                       : std::string();
        const std::string imageFid = data.get("imageFid", "").asString();

        // 组装上下文用的 text：与原请求一致；带图且为空时补默认文案。
        std::string text = t.req.isMember("text") && t.req["text"].isString()
                               ? t.req["text"].asString()
                               : std::string();
        if (data.isMember("retryText")) text = data["retryText"].asString();
        if (trim(text).empty() && !imageFid.empty())
            text = "请查看并分析这张图片";

        const auto gid = parseId(t.req.get("gid","").asString());
        const auto bid = parseId(t.req.get("bid","").asString());
        const std::string askerName =
            data.isMember("message") && data["message"].isMember("name")
                ? data["message"]["name"].asString() : std::string();
        const sqlite3_int64 questionMid =
            data.isMember("message") && data["message"].isMember("mid")
                ? parseId(data["message"]["mid"].asString()) : 0;

        const auto key=std::to_string(questionMid);
        if(generating.count(key)) throw std::invalid_argument("该问题正在回复中");
        // 解析有效的 provider/model（同时用于 supportsVision 与头像回退）。
        const std::string cid = data.get("cid","").asString();
        ai::Config config;
        std::string provider, model;
        if (!cid.empty()) {
            config = relay::getConfig(db, data["owner"].asString(), cid);
            provider = config.provider;
            model = config.model;
        } else {
            provider = "deepseek";
            const char* m = std::getenv("DEEPSEEK_MODEL");
            model = (m && *m) ? m : "deepseek-flash";
        }

        // 多模态图片：先做成员/视觉能力/图片读取校验，全部通过才广播与调用 AI，
        // 避免 sendOk 之后再失败造成重复响应。
        std::string imageDataUrl;
        if (!imageFid.empty()) {
            const sqlite3_int64 me = parseId(uid);
            if (!groupMember(gid, me))
                throw std::invalid_argument("非群成员，无法提问");
            if (!ai::supportsVision(provider, model))
                throw std::invalid_argument(
                    "当前 AI 使用的模型不支持多模态图片识别，请切换到支持视觉的模型（如 Gemini、豆包或 GPT）");
            imageDataUrl = relay::readGroupImageDataUrl(db, gid, parseId(imageFid));
        }

        // 先组装上下文（读 DB，可能抛业务错误），避免 sendOk 后再失败造成重复响应。
        auto messages = relay::assembleContext(db, gid, bid, prompt, questionMid,
                                               askerName, text);
        const auto quote=data["message"].get("quote",Json::nullValue);
        if (quote.isObject())
            messages.back().content="引用 "+quote["name"].asString()+" 的消息："+quote["text"].asString()+"\n"+messages.back().content;
        if (!imageDataUrl.empty())
            messages.back().imageDataUrls.push_back(imageDataUrl);

        Json::Value resp = data;
        resp.removeMember("retryText");
        resp.removeMember("owner");
        resp.removeMember("cid");
        resp.removeMember("prompt");    // 绝不把 prompt 暴露给客户端。
        resp.removeMember("imageFid");  // 内部字段，剥离。

        receipt.commit(data);
        sendOk(t.conn, t.id, "askBot", resp);

        // 先广播提问（data.message 为提问消息，含发件人）。
        if (!data.isMember("retryText") && resp.isMember("message"))
            broadcast(resp["message"], recipients);

        auto conn = t.conn;
        const std::string id = t.id;
        Json::Value req = t.req;
        const auto asker=data["message"]["from"].asString();
        const auto owner=data["owner"].asString();
        req["asker"]=asker;
        auto partial=std::make_shared<std::string>();
        auto stopped=std::make_shared<std::atomic_bool>(false);
        auto audience=std::make_shared<Audience>();
        audience->users=recipients;
        auto push = [this, audience, gid, bid, questionMid, stopped, partial](const std::string& part) {
            if (!part.empty() && stopped->load()) return;
            if (!part.empty()) partial->append(part);
            Json::Value ev;
            ev["type"] = part.empty() ? "botStreamEnd" : "botDelta";
            ev["gid"] = std::to_string(gid);
            ev["bid"] = std::to_string(bid);
            ev["questionMid"] = std::to_string(questionMid);
            ev["text"] = part;
            const auto payload = jsonStr(ev);
            std::lock_guard<std::mutex> lock(audience->mutex);
            for (auto& c : online.collect(audience->users))
                if (c && c->connected()) c->send(payload);
        };
        auto cancel = [push] { push(""); };
        auto callback = [this, conn, id, uid, req, questionMid, cancel](
            bool ok, std::string answer) {
            // 在 ai 后台线程触发：仅投递任务，不访问 sqlite3*；由工作线程串行处理。
            Task bt;
            bt.kind = Task::Kind::BotReply;
            bt.conn = conn;
            bt.id = id;
            bt.req = req;
            bt.req["questionMid"] = std::to_string(questionMid);
            bt.cancelStream = cancel;
            bt.botUid = uid;
            bt.botOk = ok;
            bt.answer = std::move(answer);
            if (!queue.tryPush(std::move(bt))) {
                cancel();
                sendError(conn, id, "askBot", "服务器繁忙，请稍后重试");
            }
        };
        bool accepted = cid.empty()
                            ? ai::submitMessages(std::move(messages), callback, push, stopped)
                            : ai::submitConfiguredMessages(
                                  std::move(config), std::move(messages), callback, push, stopped);
        if(accepted) {
            Json::Value info;
            info["type"]="botStarted";
            info["gid"]=std::to_string(gid);
            info["bid"]=std::to_string(bid);
            info["mid"]=key;
            info["name"]=data["botName"];
            info["asker"]=asker;
            generating[key]={asker,owner,stopped,partial,info,audience};
            for(auto& c:online.collect({asker,owner})) sendJson(c,info);
        }
        else
            sendError(conn, t.id, "askBot", "AI 服务不可用或繁忙，请稍后重试");
    }

    // 工作线程处理 AI 回答：成功调 botReply 写入并广播；失败向发起方返回 error。
    void processBotReply(const Task& t) {
        auto entry=generating.extract(t.req["questionMid"].asString());
        if(entry.empty()) return;
        const auto& job=entry.mapped();
        const bool stopped=job.stopped->load();
        if(job.recalled){t.cancelStream();return;}
        if (!t.botOk && !stopped) {
            t.cancelStream();
            sendError(t.conn, t.id, "askBot",
                      t.answer.empty() ? "AI 服务暂时不可用，请稍后重试" : t.answer);
            return;
        }
        try {
            std::vector<std::string> recipients;
            auto request=t.req;
            request["stopped"]=stopped;
            std::string answer=stopped?*job.partial:t.answer;
            if(stopped && trim(answer).empty())answer="已停止生成";
            Json::Value msg = relay::botReply(db,t.botUid,request,answer,recipients);
            msg["message"]["questionMid"] = t.req["questionMid"];
            broadcast(msg["message"], recipients);
            if(!stopped) maybeAutoCompact(t.req);
        } catch (const std::invalid_argument& e) {
            t.cancelStream();
            sendError(t.conn, t.id, "askBot", e.what());
        } catch (...) {
            t.cancelStream();
            sendError(t.conn, t.id, "askBot", "服务器内部错误");
        }
    }

    // ---- 记忆压缩：手动触发 / 后台自动触发 / 完成回写 ----

    void handleCompactBot(const Task& t, const std::string& uid) {
        const auto gid = parseId(t.req.get("gid","").asString());
        const auto bid = parseId(t.req.get("bid","").asString());
        relay::validateCompact(db, uid, gid, bid);
        if (isCompacting(gid, bid)) throw std::invalid_argument("正在压缩记忆，请稍候");
        auto job = relay::prepareCompaction(db, gid, bid, 2);
        if (!job.hasWork) throw std::invalid_argument("当前对话轮数较少，暂无需压缩");
        ai::Config cfg;
        const ai::Config* cfgPtr = nullptr;
        if (!job.cid.empty()) {
            cfg = relay::getConfig(db, job.ownerUid, job.cid);
            cfgPtr = &cfg;
        }
        if (!startCompaction(gid, bid, job.untilMid, std::move(job.messages), cfgPtr))
            throw std::invalid_argument("AI 服务不可用或繁忙，请稍后重试");
        Json::Value out;
        out["started"] = true;
        out["memory"] = relay::memoryView(db, gid, bid, true);
        sendOk(t.conn, t.id, "compactBot", out);
    }

    bool startCompaction(std::int64_t gid, std::int64_t bid, std::int64_t untilMid,
                         std::vector<ai::Message> messages, const ai::Config* cfg) {
        beginCompaction(gid, bid);
        auto cb = [this, gid, bid, untilMid, epoch=recallEpoch[gid]](bool ok, std::string summary) {
            // AI 后台线程：仅投递任务，不访问 sqlite3*。
            Task ct;
            ct.kind = Task::Kind::Compact;
            ct.epoch=epoch;
            ct.gid = gid;
            ct.bid = bid;
            ct.untilMid = untilMid;
            ct.botOk = ok;
            ct.answer = std::move(summary);
            if (!queue.tryPush(std::move(ct))) endCompaction(gid, bid);
        };
        bool accepted = false;
        try {
            accepted = cfg ? ai::submitConfiguredMessages(*cfg, std::move(messages), std::move(cb))
                           : ai::submitMessages(std::move(messages), std::move(cb));
        } catch (...) {
            accepted = false;  // 提交抛异常也视为未受理，释放占位
        }
        if (!accepted) endCompaction(gid, bid);
        return accepted;
    }

    // botReply 写入回答后检查是否触发后台自动压缩（>=16 条或 >=3600 tokens，保留最新 6 条）。
    void maybeAutoCompact(const Json::Value& req) {
        try {
            const auto gid = parseId(req.get("gid","").asString());
            const auto bid = parseId(req.get("bid","").asString());
            if (isCompacting(gid, bid)) return;
            const auto stats = relay::uncompressedStats(db, gid, bid);
            if (stats.count < 16 && stats.tokens < 3600.0) return;
            auto job = relay::prepareCompaction(db, gid, bid, 6);
            if (!job.hasWork) return;
            ai::Config cfg;
            const ai::Config* cfgPtr = nullptr;
            if (!job.cid.empty()) {
                cfg = relay::getConfig(db, job.ownerUid, job.cid);
                cfgPtr = &cfg;
            }
            startCompaction(gid, bid, job.untilMid, std::move(job.messages), cfgPtr);
        } catch (...) {
            // 后台尽力而为，出错不打断回答流程。
        }
    }

    // 工作线程处理压缩完成：回写摘要、解除占位、广播 botMemoryChanged。
    // 失败也广播，使客户端能解除 compacting:true 的占用态。
    void processCompact(const Task& t) {
        endCompaction(t.gid, t.bid);
        if (t.botOk && t.epoch==recallEpoch[t.gid]) {
            try {
                relay::saveSummary(db, t.gid, t.bid, t.untilMid, t.answer);
            } catch (const std::exception& e) {
                std::cerr << "[v2 gateway] 记忆压缩失败: " << e.what() << std::endl;
            }
        }
        broadcastMemoryChanged(std::to_string(t.gid), std::to_string(t.bid));
    }

    void broadcastMemoryChanged(const std::string& gidStr, const std::string& bidStr) {
        std::vector<std::string> recipients;
        try {
            recipients = relay::groupMemberUids(db, parseId(gidStr));
        } catch (...) {
            return;
        }
        Json::Value ev;
        ev["type"] = "botMemoryChanged";
        ev["gid"] = gidStr;
        ev["bid"] = bidStr;
        const std::string payload = jsonStr(ev);
        for (auto& c : online.collect(recipients))
            if (c && c->connected()) c->send(payload);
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

    // 群成员校验（多模态 askBot 前置检查用）。
    bool groupMember(sqlite3_int64 gid, sqlite3_int64 uid) {
        sqlite3_stmt* st = nullptr;
        if (sqlite3_prepare_v2(db,
                               "SELECT 1 FROM group_members WHERE gid = ? AND uid = ?",
                               -1, &st, nullptr) != SQLITE_OK) {
            if (st) sqlite3_finalize(st);
            throw std::runtime_error("数据库错误");
        }
        sqlite3_bind_int64(st, 1, gid);
        sqlite3_bind_int64(st, 2, uid);
        const bool found = (sqlite3_step(st) == SQLITE_ROW);
        sqlite3_finalize(st);
        return found;
    }

    // removeBot 前读取 AI 展示名（name #编号），供删除后的系统消息使用。
    std::string botDisplayName(const Json::Value& req) {
        const auto gid = parseId(req.get("gid", "").asString());
        const auto bid = parseId(req.get("bid", "").asString());
        sqlite3_stmt* st = nullptr;
        if (sqlite3_prepare_v2(
                db, "SELECT display_name FROM named_bots WHERE gid = ? AND bid = ?",
                -1, &st, nullptr) != SQLITE_OK) {
            if (st) sqlite3_finalize(st);
            throw std::runtime_error("数据库错误");
        }
        sqlite3_bind_int64(st, 1, gid);
        sqlite3_bind_int64(st, 2, bid);
        std::string name;
        if (sqlite3_step(st) == SQLITE_ROW) {
            const unsigned char* t = sqlite3_column_text(st, 0);
            if (t) name = reinterpret_cast<const char*>(t);
        }
        sqlite3_finalize(st);
        if (name.empty())
            throw std::invalid_argument("AI 不存在");
        return name;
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

        Task t;
        t.conn = conn;
        t.id = id;
        t.op = op;
        t.req = root;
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
