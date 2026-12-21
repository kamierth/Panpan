// RelayChat 轻聊 —— 服务端（server 分工）
//
// 本文件与根目录 CMakeLists.txt 属于 server 分工。
// ai 接口（server/ai.hpp、server/ai.cpp 由 ai 分工实现）此处仅按协议调用：
//   namespace ai {
//     bool ready();
//     bool submit(std::string prompt, std::string text,
//                 std::function<void(bool, std::string)> done);
//   }
//
// 并发与生命周期设计：
//   - 全局仅用 gRoomsMutex 维护「房间名 -> Room」映射，绝不持全局锁发送。
//   - 每个 Room 自带互斥量保证房内有序；广播前序列化一次、锁外发送。
//   - 连接上下文保存房间与昵称，断开时清理成员并释放空房。
//   - AI 回调只持有 Room 的 weak_ptr，房间释放后回调自动失效。

#include <drogon/drogon.h>
#include <drogon/WebSocketController.h>
#include <json/json.h>

#include "ai.hpp"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <deque>
#include <iostream>
#include <memory>
#include <mutex>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace {

// ---- 协议常量 ----
constexpr int kNameMaxLen = 24;
constexpr int kTextMaxLen = 2000;
constexpr int kRoleMaxLen = 24;
constexpr int kPromptMaxLen = 1500;
constexpr std::size_t kHistoryMax = 100;
constexpr std::size_t kMaxMessageBytes = 64 * 1024;  // 单帧/单消息大小上限

int64_t nowMs() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
               std::chrono::system_clock::now().time_since_epoch())
        .count();
}

std::atomic<std::uint64_t> gNextId{1};

std::string nextId() {
    return std::to_string(gNextId.fetch_add(1, std::memory_order_relaxed));
}

// 返回 UTF-8 码点个数；非法 UTF-8 返回 -1。
int utf8Len(const std::string& s) {
    int n = 0;
    const std::size_t len = s.size();
    std::size_t i = 0;
    while (i < len) {
        const unsigned char c = static_cast<unsigned char>(s[i]);
        if (c < 0x80) {
            i += 1;
        } else if ((c & 0xE0) == 0xC0) {  // 2 字节
            if (i + 1 >= len)
                return -1;
            if ((static_cast<unsigned char>(s[i + 1]) & 0xC0) != 0x80)
                return -1;
            if (c < 0xC2)
                return -1;  // 拒绝过长编码
            i += 2;
        } else if ((c & 0xF0) == 0xE0) {  // 3 字节
            if (i + 2 >= len)
                return -1;
            if ((static_cast<unsigned char>(s[i + 1]) & 0xC0) != 0x80)
                return -1;
            if ((static_cast<unsigned char>(s[i + 2]) & 0xC0) != 0x80)
                return -1;
            const unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
            if (c == 0xE0 && c1 < 0xA0)
                return -1;  // 过长编码
            if (c == 0xED && c1 >= 0xA0)
                return -1;  // 代理区
            i += 3;
        } else if ((c & 0xF8) == 0xF0) {  // 4 字节
            if (i + 3 >= len)
                return -1;
            for (int k = 1; k <= 3; ++k)
                if ((static_cast<unsigned char>(s[i + k]) & 0xC0) != 0x80)
                    return -1;
            const unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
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

Json::Value messageJson(const std::string& id, const std::string& name,
                        const std::string& text, int64_t ts,
                        const std::string& kind, const std::string& role) {
    Json::Value v;
    v["type"] = "message";
    v["id"] = id;
    v["name"] = name;
    v["text"] = text;
    v["ts"] = static_cast<Json::Int64>(ts);
    v["kind"] = kind;
    v["role"] = role;
    return v;
}

Json::Value usersJson(const std::vector<std::string>& users) {
    Json::Value v;
    v["type"] = "users";
    Json::Value arr(Json::arrayValue);
    for (const auto& u : users)
        arr.append(u);
    v["users"] = arr;
    return v;
}

Json::Value errorJson(const std::string& msg) {
    Json::Value v;
    v["type"] = "error";
    v["message"] = msg;
    return v;
}

Json::Value welcomeJson(const std::string& room, const std::string& name,
                        bool aiReady, const std::vector<std::string>& users,
                        const std::deque<Json::Value>& history) {
    Json::Value v;
    v["type"] = "welcome";
    v["ts"] = static_cast<Json::Int64>(nowMs());
    v["room"] = room;
    v["name"] = name;
    v["aiReady"] = aiReady;
    Json::Value u(Json::arrayValue);
    for (const auto& x : users)
        u.append(x);
    v["users"] = u;
    Json::Value h(Json::arrayValue);
    for (const auto& x : history)
        h.append(x);
    v["history"] = h;
    return v;
}

// ---- 房间 ----
class Room {
public:
    explicit Room(std::string name) : name_(std::move(name)) {}

    // 房间锁：保证同一房间内消息有序、昵称唯一。
    std::mutex mutex_;
    std::string name_;
    std::vector<std::string> users_;  // 加入顺序
    std::unordered_map<std::string, drogon::WebSocketConnectionPtr> members_;  // 昵称 -> 连接
    std::deque<Json::Value> history_;  // 最近 100 条
};

std::mutex gRoomsMutex;
std::unordered_map<std::string, std::shared_ptr<Room>> gRooms;

std::shared_ptr<Room> getOrCreateRoom(const std::string& name) {
    std::lock_guard<std::mutex> lk(gRoomsMutex);
    auto it = gRooms.find(name);
    if (it != gRooms.end())
        return it->second;
    auto room = std::make_shared<Room>(name);
    gRooms.emplace(name, room);
    return room;
}

std::shared_ptr<Room> findRoom(const std::string& name) {
    std::lock_guard<std::mutex> lk(gRoomsMutex);
    auto it = gRooms.find(name);
    return it == gRooms.end() ? nullptr : it->second;
}

// 把一条消息追加进历史并广播：序列化一次，锁外发送。
void appendAndBroadcast(const std::shared_ptr<Room>& room,
                        const std::string& author, const std::string& text,
                        const std::string& kind, const std::string& role) {
    if (!room)
        return;
    Json::Value msg = messageJson(nextId(), author, text, nowMs(), kind, role);
    std::string payload = jsonStr(msg);
    std::vector<drogon::WebSocketConnectionPtr> targets;
    {
        std::lock_guard<std::mutex> lk(room->mutex_);
        room->history_.push_back(msg);
        while (room->history_.size() > kHistoryMax)
            room->history_.pop_front();
        targets.reserve(room->members_.size());
        for (const auto& kv : room->members_)
            targets.push_back(kv.second);
    }
    for (const auto& t : targets)
        if (t->connected())
            t->send(payload);
}

// 广播一个 JSON 事件（不入历史）。
void broadcastJson(const std::shared_ptr<Room>& room, const Json::Value& v) {
    if (!room)
        return;
    std::string payload = jsonStr(v);
    std::vector<drogon::WebSocketConnectionPtr> targets;
    {
        std::lock_guard<std::mutex> lk(room->mutex_);
        targets.reserve(room->members_.size());
        for (const auto& kv : room->members_)
            targets.push_back(kv.second);
    }
    for (const auto& t : targets)
        if (t->connected())
            t->send(payload);
}

void tryReleaseRoom(const std::string& name, const std::shared_ptr<Room>& room) {
    std::lock_guard<std::mutex> lk(gRoomsMutex);
    auto it = gRooms.find(name);
    // 指针相同才移除，避免误删同名新房间。
    if (it != gRooms.end() && it->second.get() == room.get()) {
        std::lock_guard<std::mutex> rl(room->mutex_);
        if (room->members_.empty())
            gRooms.erase(it);
    }
}

void removeMember(const std::string& roomName, const std::string& nick) {
    auto room = findRoom(roomName);
    if (!room)
        return;
    std::string usersPayload;
    std::vector<drogon::WebSocketConnectionPtr> targets;
    bool empty = false;
    {
        std::lock_guard<std::mutex> lk(room->mutex_);
        auto it = room->members_.find(nick);
        if (it == room->members_.end())
            return;  // 已移除
        room->members_.erase(it);
        room->users_.erase(std::remove(room->users_.begin(), room->users_.end(), nick),
                           room->users_.end());
        usersPayload = jsonStr(usersJson(room->users_));
        for (const auto& kv : room->members_)
            targets.push_back(kv.second);
        empty = room->members_.empty();
    }
    for (const auto& t : targets)
        if (t->connected())
            t->send(usersPayload);
    if (empty)
        tryReleaseRoom(roomName, room);
}

struct ConnState {
    std::string room;
    std::string name;
};

}  // namespace

// ---- WebSocket 控制器 ----
class RelayChatController
    : public drogon::WebSocketController<RelayChatController> {
public:
    void handleNewMessage(const drogon::WebSocketConnectionPtr& wsConnPtr,
                          std::string&& message,
                          const drogon::WebSocketMessageType& type) override {
        if (type != drogon::WebSocketMessageType::Text)
            return;  // 忽略二进制与控制帧

        if (message.size() > kMaxMessageBytes) {
            sendTo(wsConnPtr, errorJson("消息过大"));
            wsConnPtr->forceClose();
            return;
        }

        Json::Value root;
        Json::CharReaderBuilder rb;
        std::string errs;
        std::unique_ptr<Json::CharReader> reader(rb.newCharReader());
        if (!reader->parse(message.data(), message.data() + message.size(),
                           &root, &errs) ||
            !root.isObject()) {
            sendTo(wsConnPtr, errorJson("无效的 JSON"));
            return;
        }

        for (const char* key : {"type", "room", "name", "text", "role", "prompt"}) {
            if (root.isMember(key) && !root[key].isString()) {
                sendTo(wsConnPtr, errorJson("字段必须为字符串"));
                return;
            }
        }
        const std::string t = root.get("type", "").asString();
        if (t == "join")
            handleJoin(wsConnPtr, root);
        else if (t == "say")
            handleSay(wsConnPtr, root);
        else if (t == "ask")
            handleAsk(wsConnPtr, root);
        else
            sendTo(wsConnPtr, errorJson("未知消息类型"));
    }

    void handleNewConnection(const drogon::HttpRequestPtr& req,
                             const drogon::WebSocketConnectionPtr& conn) override {
        const auto& origin = req->getHeader("origin");
        if (!origin.empty() && origin != "http://127.0.0.1:8090" &&
            origin != "http://localhost:8090")
            conn->forceClose();
    }

    void handleConnectionClosed(const drogon::WebSocketConnectionPtr& wsConnPtr) override {
        auto st = stateOf(wsConnPtr);
        if (!st || st->room.empty())
            return;
        removeMember(st->room, st->name);
    }

    WS_PATH_LIST_BEGIN
    WS_PATH_ADD("/ws");
    WS_PATH_LIST_END

private:
    static std::shared_ptr<ConnState> stateOf(
        const drogon::WebSocketConnectionPtr& c) {
        return c->getContext<ConnState>();
    }

    void sendTo(const drogon::WebSocketConnectionPtr& c, const Json::Value& v) {
        if (c && c->connected())
            c->send(jsonStr(v));
    }

    void handleJoin(const drogon::WebSocketConnectionPtr& c,
                    const Json::Value& root) {
        if (auto st = stateOf(c); st && !st->room.empty()) {
            sendTo(c, errorJson("已加入房间"));
            return;
        }

        const std::string roomName = root.get("room", "").asString();
        const std::string name = root.get("name", "").asString();
        const int rl = utf8Len(roomName);
        const int nl = utf8Len(name);
        if (rl < 1 || rl > kNameMaxLen || nl < 1 || nl > kNameMaxLen) {
            sendTo(c, errorJson("房间名和昵称需为 1-24 字符"));
            c->forceClose();
            return;
        }

        const bool aiReady = ai::ready();
        auto room = getOrCreateRoom(roomName);

        bool dup = false;
        std::string welcomePayload, usersPayload;
        std::vector<drogon::WebSocketConnectionPtr> targets;
        {
            std::lock_guard<std::mutex> lk(room->mutex_);
            if (room->members_.count(name)) {
                dup = true;
            } else {
                auto st = std::make_shared<ConnState>(ConnState{roomName, name});
                c->setContext(st);
                room->members_[name] = c;
                room->users_.push_back(name);
                welcomePayload =
                    jsonStr(welcomeJson(roomName, name, aiReady, room->users_,
                                        room->history_));
                usersPayload = jsonStr(usersJson(room->users_));
                targets.reserve(room->members_.size());
                for (const auto& kv : room->members_)
                    targets.push_back(kv.second);
            }
        }

        if (dup) {
            sendTo(c, errorJson("昵称已被占用"));
            c->forceClose();
            return;
        }

        c->send(welcomePayload);
        for (const auto& t : targets)
            if (t->connected())
                t->send(usersPayload);
    }

    void handleSay(const drogon::WebSocketConnectionPtr& c,
                   const Json::Value& root) {
        auto st = stateOf(c);
        if (!st || st->room.empty()) {
            sendTo(c, errorJson("请先加入房间"));
            return;
        }
        const std::string text = root.get("text", "").asString();
        if (utf8Len(text) < 1 || utf8Len(text) > kTextMaxLen) {
            sendTo(c, errorJson("消息长度需为 1-2000 字符"));
            return;
        }
        appendAndBroadcast(findRoom(st->room), st->name, text, "human", "");
    }

    void handleAsk(const drogon::WebSocketConnectionPtr& c,
                   const Json::Value& root) {
        auto st = stateOf(c);
        if (!st || st->room.empty()) {
            sendTo(c, errorJson("请先加入房间"));
            return;
        }
        const std::string text = root.get("text", "").asString();
        const std::string role = root.get("role", "").asString();
        const std::string prompt = root.get("prompt", "").asString();
        const int tl = utf8Len(text);
        const int rl = utf8Len(role);
        const int pl = utf8Len(prompt);
        if (tl < 1 || tl > kTextMaxLen) {
            sendTo(c, errorJson("问题长度需为 1-2000 字符"));
            return;
        }
        if (rl < 1 || rl > kRoleMaxLen) {
            sendTo(c, errorJson("角色名需为 1-24 字符"));
            return;
        }
        if (pl < 1 || pl > kPromptMaxLen) {
            sendTo(c, errorJson("角色设定需为 1-1500 字符"));
            return;
        }
        if (!ai::ready()) {
            sendTo(c, errorJson("未配置 AI 密钥，提问暂不可用"));
            return;
        }

        auto room = findRoom(st->room);
        if (!room)
            return;

        // 先广播 question（kind=question，role=角色名）。
        appendAndBroadcast(room, st->name, text, "question", role);

        // 后台生成最终 ai 回答；只持有 weak_ptr，房间释放后回调失效。
        std::weak_ptr<Room> weak = room;
        bool accepted = ai::submit(prompt, text,
                                   [weak, role](bool ok, const std::string& answer) {
            auto r = weak.lock();
            if (!r)
                return;  // 房间已释放
            if (ok) {
                // AI 的 name 等于角色名。
                appendAndBroadcast(r, role, answer, "ai", role);
            } else {
                broadcastJson(r, errorJson(answer.empty() ? "AI 服务暂时不可用"
                                                          : answer));
            }
        });
        if (!accepted)
            broadcastJson(room, errorJson("AI 服务繁忙，请稍后重试"));
    }
};

int main(int argc, char** argv) {
    const bool testing = argc == 2 && std::string(argv[1]) == "--test-server";
    if (testing && (!std::getenv("RELAY_DB") || !std::getenv("RELAY_KEYS"))) return 2;
    const int port = testing ? 8091 : 8090;
    std::cout << "RelayChat server listening on 127.0.0.1:" << port <<
                 " "
                 "(static ./web, websocket /ws)"
              << std::endl;
    drogon::app().addListener("127.0.0.1", port);
    drogon::app().setDocumentRoot("web");
    drogon::app().run();
    return 0;
}
