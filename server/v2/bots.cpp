// RelayChat 轻聊 V3 —— bots 分工文件
// 仅实现 server/v2/bots.h 中的 relay::initBots / relay::bots / relay::botReply。
//
// 设计要点（对应 V3.md 的 bots 分工）：
//   * namespace relay；提问复用 chat.h 的 relay::chat 走群消息写入与 recipients 收集。
//   * 表：bots(bid AUTOINCREMENT, gid, name, avatar, prompt)，gid 关联 groups。
//   * 权限：仅群主增删机器人；群员可查看与提问；绝不把 prompt 暴露给他人。
//   * 头像为 default 或 data:image/jpeg;base64,... 最长 16000；提示词 1-1500。
//   * AI 回答由 botReply 写入 messages，sender 取负数 bid，from 为负数字符串。
//   * 业务错误抛 std::invalid_argument(中文)，数据库等异常抛 std::runtime_error。
//   * 本模块运行于 gateway 独占的后台串行线程，不自行开线程。

#include "bots.h"

#include "chat.h"

#include <json/json.h>
#include <sqlite3.h>

#include <chrono>
#include <cstdint>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace relay {
namespace {

constexpr int kBotNameMax = 24;
constexpr int kPromptMax = 1500;
constexpr int kAvatarMax = 16000;
constexpr int kTextMaxLen = 2000;
constexpr const char* kAvatarPrefix = "data:image/jpeg;base64,";

std::int64_t nowMs() {
  using namespace std::chrono;
  return duration_cast<milliseconds>(system_clock::now().time_since_epoch()).count();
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
      if (i + 1 >= len) return -1;
      if ((static_cast<unsigned char>(s[i + 1]) & 0xC0) != 0x80) return -1;
      if (c < 0xC2) return -1;
      i += 2;
    } else if ((c & 0xF0) == 0xE0) {
      if (i + 2 >= len) return -1;
      if ((static_cast<unsigned char>(s[i + 1]) & 0xC0) != 0x80) return -1;
      if ((static_cast<unsigned char>(s[i + 2]) & 0xC0) != 0x80) return -1;
      const unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
      if (c == 0xE0 && c1 < 0xA0) return -1;
      if (c == 0xED && c1 >= 0xA0) return -1;
      i += 3;
    } else if ((c & 0xF8) == 0xF0) {
      if (i + 3 >= len) return -1;
      for (int k = 1; k <= 3; ++k)
        if ((static_cast<unsigned char>(s[i + k]) & 0xC0) != 0x80) return -1;
      const unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
      if (c == 0xF0 && c1 < 0x90) return -1;
      if (c == 0xF4 && c1 >= 0x90) return -1;
      i += 4;
    } else {
      return -1;
    }
    ++n;
  }
  return n;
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

// 保留前 maxCp 个 UTF-8 码点；不完整或非法序列即截断。
std::string utf8Truncate(const std::string& s, int maxCp) {
  int n = 0;
  std::size_t i = 0;
  const std::size_t len = s.size();
  while (i < len && n < maxCp) {
    const unsigned char c = static_cast<unsigned char>(s[i]);
    std::size_t adv = 1;
    if (c < 0x80) {
      adv = 1;
    } else if ((c & 0xE0) == 0xC0) {
      adv = 2;
    } else if ((c & 0xF0) == 0xE0) {
      adv = 3;
    } else if ((c & 0xF8) == 0xF0) {
      adv = 4;
    } else {
      break;
    }
    if (i + adv > len) break;
    i += adv;
    ++n;
  }
  return s.substr(0, i);
}

// ---------- SQLite 工具 ----------

struct Stmt {
  sqlite3_stmt* p = nullptr;

  Stmt(sqlite3* db, const char* sql) {
    if (sqlite3_prepare_v2(db, sql, -1, &p, nullptr) != SQLITE_OK) {
      if (p) { sqlite3_finalize(p); p = nullptr; }
      throw std::runtime_error("数据库错误");
    }
  }
  ~Stmt() { if (p) sqlite3_finalize(p); }
  Stmt(const Stmt&) = delete;
  Stmt& operator=(const Stmt&) = delete;

  void bindText(int i, const std::string& v) {
    sqlite3_bind_text(p, i, v.data(), static_cast<int>(v.size()), SQLITE_TRANSIENT);
  }
  void bindInt64(int i, sqlite3_int64 v) { sqlite3_bind_int64(p, i, v); }
  bool step() { return sqlite3_step(p) == SQLITE_ROW; }
  void exec() {
    int rc = sqlite3_step(p);
    if (rc != SQLITE_DONE && rc != SQLITE_ROW)
      throw std::runtime_error("数据库错误");
  }
  std::string colText(int i) {
    const unsigned char* t = sqlite3_column_text(p, i);
    return t ? reinterpret_cast<const char*>(t) : "";
  }
  sqlite3_int64 colInt64(int i) { return sqlite3_column_int64(p, i); }
};

struct Tx {
  sqlite3* db;
  bool done = false;

  explicit Tx(sqlite3* d) : db(d) {
    char* err = nullptr;
    if (sqlite3_exec(db, "BEGIN IMMEDIATE", nullptr, nullptr, &err) != SQLITE_OK) {
      std::string m = err ? err : "开启事务失败";
      sqlite3_free(err);
      throw std::runtime_error(m);
    }
  }
  ~Tx() {
    if (!done) {
      char* err = nullptr;
      sqlite3_exec(db, "ROLLBACK", nullptr, nullptr, &err);
      sqlite3_free(err);
    }
  }
  void commit() {
    if (done) return;
    char* err = nullptr;
    if (sqlite3_exec(db, "COMMIT", nullptr, nullptr, &err) != SQLITE_OK) {
      std::string m = err ? err : "提交事务失败";
      sqlite3_free(err);
      throw std::runtime_error(m);
    }
    done = true;
  }
};

// ---------- 群/成员只读查询（表由 chat 模块建） ----------

// 返回群主；群不存在抛业务错误。
sqlite3_int64 groupOwner(sqlite3* db, sqlite3_int64 gid) {
  Stmt st(db, "SELECT owner FROM groups WHERE gid = ?");
  st.bindInt64(1, gid);
  if (!st.step()) throw std::invalid_argument("群不存在");
  return st.colInt64(0);
}

bool isMember(sqlite3* db, sqlite3_int64 gid, sqlite3_int64 uid) {
  Stmt st(db, "SELECT 1 FROM group_members WHERE gid = ? AND uid = ?");
  st.bindInt64(1, gid);
  st.bindInt64(2, uid);
  return st.step();
}

void validateAvatar(const std::string& a) {
  if (a == "default") return;
  static const std::string prefix = kAvatarPrefix;
  if (a.size() > static_cast<std::size_t>(kAvatarMax) ||
      a.compare(0, prefix.size(), prefix) != 0)
    throw std::invalid_argument(
        "头像须为 default 或 data:image/jpeg;base64,... 且不超过 16000 字符");
}

// ---------- 各操作 ----------

Json::Value listBots(sqlite3* db, const std::string& uid, const Json::Value& req) {
  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  (void)groupOwner(db, gid);  // 校验群存在
  if (!isMember(db, gid, me)) throw std::invalid_argument("非群成员");

  Json::Value arr(Json::arrayValue);
  Stmt st(db, "SELECT bid, name, avatar FROM bots WHERE gid = ? ORDER BY bid");
  st.bindInt64(1, gid);
  while (st.step()) {
    Json::Value b;
    b["bid"] = std::to_string(st.colInt64(0));
    b["name"] = st.colText(1);
    b["avatar"] = st.colText(2);
    arr.append(std::move(b));
  }

  Json::Value out;
  out["bots"] = std::move(arr);
  return out;
}

Json::Value opAddBot(sqlite3* db, const std::string& uid, const Json::Value& req) {
  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  if (groupOwner(db, gid) != me) throw std::invalid_argument("仅群主可管理机器人");

  const std::string name = trim(req.get("name", "").asString());
  const int nameLen = utf8Len(name);
  if (nameLen < 1 || nameLen > kBotNameMax)
    throw std::invalid_argument("机器人名称需为 1-24 字符");

  const std::string avatar = req.get("avatar", "").asString();
  validateAvatar(avatar);

  const std::string prompt = req.get("prompt", "").asString();
  const int promptLen = utf8Len(prompt);
  if (promptLen < 1 || promptLen > kPromptMax)
    throw std::invalid_argument("提示词需为 1-1500 字符");

  {
    Tx tx(db);
    Stmt ins(db, "INSERT INTO bots(gid, name, avatar, prompt) VALUES(?, ?, ?, ?)");
    ins.bindInt64(1, gid);
    ins.bindText(2, name);
    ins.bindText(3, avatar);
    ins.bindText(4, prompt);
    ins.exec();
    tx.commit();
  }
  return listBots(db, uid, req);
}

Json::Value opRemoveBot(sqlite3* db, const std::string& uid, const Json::Value& req) {
  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  if (groupOwner(db, gid) != me) throw std::invalid_argument("仅群主可管理机器人");
  sqlite3_int64 bid = parseId(req.get("bid", "").asString());

  {
    Tx tx(db);
    Stmt del(db, "DELETE FROM bots WHERE gid = ? AND bid = ?");
    del.bindInt64(1, gid);
    del.bindInt64(2, bid);
    del.exec();
    tx.commit();
  }
  return listBots(db, uid, req);
}

Json::Value opAskBot(sqlite3* db, const std::string& uid, const Json::Value& req,
                     std::vector<std::string>& recipients) {
  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  sqlite3_int64 bid = parseId(req.get("bid", "").asString());
  if (!isMember(db, gid, me)) throw std::invalid_argument("非群成员，无法提问");

  std::string name, avatar, prompt;
  {
    Stmt st(db, "SELECT name, avatar, prompt FROM bots WHERE gid = ? AND bid = ?");
    st.bindInt64(1, gid);
    st.bindInt64(2, bid);
    if (!st.step()) throw std::invalid_argument("机器人不存在");
    name = st.colText(0);
    avatar = st.colText(1);
    prompt = st.colText(2);
  }

  const std::string text = req.get("text", "").asString();
  const int len = utf8Len(text);
  if (len < 1 || len > kTextMaxLen)
    throw std::invalid_argument("提问内容需为 1-2000 字符");

  // 提问复用 chat 的 send：以 "@名字 " 开头写入群消息并填充 recipients。
  Json::Value sendReq;
  sendReq["op"] = "send";
  sendReq["kind"] = "group";
  sendReq["target"] = std::to_string(gid);
  sendReq["text"] = "@" + name + " " + text;
  Json::Value sent = chat(db, uid, sendReq, recipients);

  Json::Value out;
  out["message"] = sent["message"];
  out["prompt"] = prompt;  // 仅供 gateway 内部使用，绝不下发
  out["botName"] = name;
  out["botAvatar"] = avatar;
  return out;
}

}  // namespace

void initBots(sqlite3* db) {
  const char* sqls[] = {
      "CREATE TABLE IF NOT EXISTS bots ("
      "bid INTEGER PRIMARY KEY AUTOINCREMENT,"
      "gid INTEGER NOT NULL,"
      "name TEXT NOT NULL,"
      "avatar TEXT NOT NULL,"
      "prompt TEXT NOT NULL"
      ");",
      "CREATE INDEX IF NOT EXISTS idx_bots_gid ON bots(gid);",
      nullptr};

  for (int i = 0; sqls[i]; ++i) {
    char* err = nullptr;
    if (sqlite3_exec(db, sqls[i], nullptr, nullptr, &err) != SQLITE_OK) {
      std::string m = err ? err : "初始化机器人模块失败";
      sqlite3_free(err);
      throw std::runtime_error(m);
    }
  }
}

Json::Value bots(sqlite3* db, const std::string& uid, const Json::Value& req,
                 std::vector<std::string>& recipients) {
  recipients.clear();
  const std::string op = req.get("op", "").asString();
  if (op == "bots") return listBots(db, uid, req);
  if (op == "addBot") return opAddBot(db, uid, req);
  if (op == "removeBot") return opRemoveBot(db, uid, req);
  if (op == "askBot") return opAskBot(db, uid, req, recipients);
  throw std::invalid_argument("未知操作");
}

Json::Value botReply(sqlite3* db, const std::string& uid, const Json::Value& req,
                     const std::string& answer, std::vector<std::string>& recipients) {
  (void)uid;  // 回答面向群内全体成员，无需再校验提问者身份
  recipients.clear();

  sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  sqlite3_int64 bid = parseId(req.get("bid", "").asString());

  std::string name, avatar;
  {
    Stmt st(db, "SELECT name, avatar FROM bots WHERE gid = ? AND bid = ?");
    st.bindInt64(1, gid);
    st.bindInt64(2, bid);
    if (!st.step()) throw std::invalid_argument("机器人不存在");
    name = st.colText(0);
    avatar = st.colText(1);
  }

  std::string text = trim(answer);
  if (text.empty()) throw std::invalid_argument("机器人回复为空");
  if (utf8Len(text) > kTextMaxLen) text = utf8Truncate(text, kTextMaxLen);

  {
    Stmt st(db, "SELECT uid FROM group_members WHERE gid = ? ORDER BY uid");
    st.bindInt64(1, gid);
    while (st.step()) recipients.push_back(std::to_string(st.colInt64(0)));
  }

  const std::int64_t ts = nowMs();
  sqlite3_int64 mid = 0;
  {
    Tx tx(db);
    Stmt ins(db,
             "INSERT INTO messages(kind, target, sender, name, avatar, text, ts) "
             "VALUES('group', ?, ?, ?, ?, ?, ?)");
    ins.bindInt64(1, gid);
    ins.bindInt64(2, -bid);  // sender 取负数 bid
    ins.bindText(3, name);
    ins.bindText(4, avatar);
    ins.bindText(5, text);
    ins.bindInt64(6, ts);
    ins.exec();
    mid = sqlite3_last_insert_rowid(db);
    tx.commit();
  }

  Json::Value message;
  message["mid"] = std::to_string(mid);
  message["kind"] = "group";
  message["target"] = std::to_string(gid);
  message["from"] = std::to_string(-bid);  // 负数字符串
  message["name"] = name;
  message["avatar"] = avatar;
  message["text"] = text;
  message["ts"] = static_cast<Json::Int64>(ts);

  Json::Value out;
  out["message"] = message;
  return out;
}

}  // namespace relay
