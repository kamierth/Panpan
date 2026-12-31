// RelayChat 轻聊 V3 —— bots 分工文件
// 仅实现 server/v2/bots.h 中的 relay::initBots / relay::bots / relay::botReply。
//
// 设计要点（对应 V3.md 的 bots 分工）：
//   * namespace relay；提问复用 chat.h 的 relay::chat 走群消息写入与 recipients 收集。
//   * 表：bots(bid AUTOINCREMENT, gid, name, avatar, prompt, cid)，gid 关联 groups；
//     cid 为 AI 配置 id（空串表示服务端默认），旧库经 ALTER 补齐。
//   * 权限：仅群主增删机器人；群员可查看与提问；绝不把 prompt 暴露给他人。
//   * 私密群（groups.private_ai = 1，仅本人为成员、含唯一 AI）：禁止 addBot/removeBot，
//     askBot 提问不带 "@名字" 前缀，botAvatar 仅本人（群主）可改。
//   * 头像为 default 或 data:image/jpeg;base64,... 最长 16000；提示词 1-1500。
//   * AI 回答由 botReply 写入 messages，sender 取负数 bid，from 为负数字符串。
//   * 业务错误抛 std::invalid_argument(中文)，数据库等异常抛 std::runtime_error。
//   * 本模块运行于 gateway 独占的后台串行线程，不自行开线程。

#include "bots.h"

#include "../ai.hpp"
#include "accounts.h"
#include "chat.h"

#include <cstdlib>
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

// 是否私密群（groups.private_ai != 0）；群不存在抛业务错误。
bool isPrivateGroup(sqlite3* db, sqlite3_int64 gid) {
  Stmt st(db, "SELECT private_ai FROM groups WHERE gid = ?");
  st.bindInt64(1, gid);
  if (!st.step()) throw std::invalid_argument("群不存在");
  return st.colInt64(0) != 0;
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

// 实际生效的模型 ID：config.model 为空时按 provider 取默认（与 ai.cpp defaultModel 保持一致）。
std::string effectiveModel(const std::string& provider, const std::string& model) {
  if (!model.empty()) return model;
  if (provider == "deepseek") {
    const char* configured=std::getenv("DEEPSEEK_MODEL");
    return configured && *configured ? configured : "deepseek-flash";
  }
  if (provider == "openai") return "gpt-5.4-mini";
  if (provider == "gemini") return "gemini-helium";
  return "";
}

// ---------- 各操作 ----------

Json::Value listBots(sqlite3* db, const std::string& uid, const Json::Value& req) {
  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  (void)groupOwner(db, gid);  // 校验群存在
  if (!isMember(db, gid, me)) throw std::invalid_argument("非群成员");

  Json::Value arr(Json::arrayValue);
  Stmt st(db, "SELECT bid, name, avatar, "
              "COALESCE((SELECT CASE WHEN provider='doubao' AND lower(model) LIKE 'kimi%' THEN 'kimi' WHEN provider='doubao' AND (lower(model) LIKE 'glm%' OR lower(model) LIKE 'chatglm%') THEN 'glm' WHEN provider='doubao' AND lower(model) NOT LIKE 'doubao-%' THEN 'ark' ELSE provider END FROM configs WHERE configs.cid=bots.cid),'deepseek'), "
              "display_name, "
              "COALESCE((SELECT provider FROM configs WHERE configs.cid=bots.cid),'deepseek'), "
              "(SELECT model FROM configs WHERE configs.cid=bots.cid) "
              "FROM named_bots bots WHERE gid = ? ORDER BY bid");
  st.bindInt64(1, gid);
  while (st.step()) {
    Json::Value b;
    b["bid"] = std::to_string(st.colInt64(0));
    b["name"] = st.colText(1);
    b["displayName"] = st.colText(4);
    b["avatar"] = st.colText(2);
    b["provider"] = st.colText(3);
    const std::string rawProvider = st.colText(5);
    const std::string rawModel = st.colText(6);
    b["model"] = effectiveModel(rawProvider, rawModel);
    b["supportsVision"] = ai::supportsVision(rawProvider, b["model"].asString());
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
  if (isPrivateGroup(db, gid)) throw std::invalid_argument("私密群不可添加机器人");

  const std::string name = trim(req.get("name", "").asString());
  const int nameLen = utf8Len(name);
  if (nameLen < 1 || nameLen > kBotNameMax)
    throw std::invalid_argument("机器人名称需为 1-24 字符");

  const std::string avatar = req.get("avatar", "").asString();
  validateAvatar(avatar);

  const std::string prompt = req.get("prompt", "").asString();
  const int promptLen = utf8Len(prompt);
  if (promptLen < 0 || promptLen > kPromptMax)
    throw std::invalid_argument("提示词不能超过 1500 字符");

  // cid 归属已由 gateway 校验，此处仅存空或已校验的配置 id。
  const std::string cid = req.get("cid", "").asString();

  {
    Tx tx(db);
    Stmt ins(db, "INSERT INTO bots(gid, name, avatar, prompt, cid) VALUES(?, ?, ?, ?, ?)");
    ins.bindInt64(1, gid);
    ins.bindText(2, name);
    ins.bindText(3, avatar);
    ins.bindText(4, prompt);
    ins.bindText(5, cid);
    ins.exec();
    tx.commit();
  }
  return listBots(db, uid, req);
}

Json::Value opRemoveBot(sqlite3* db, const std::string& uid, const Json::Value& req) {
  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  if (groupOwner(db, gid) != me) throw std::invalid_argument("仅群主可管理机器人");
  if (isPrivateGroup(db, gid)) throw std::invalid_argument("私密群不可移除机器人");
  sqlite3_int64 bid = parseId(req.get("bid", "").asString());

  {
    Tx tx(db);
    Stmt del(db, "DELETE FROM bots WHERE gid = ? AND bid = ?");
    del.bindInt64(1, gid);
    del.bindInt64(2, bid);
    del.exec();
    Stmt mem(db, "DELETE FROM bot_memory WHERE gid = ? AND bid = ?");
    mem.bindInt64(1, gid);
    mem.bindInt64(2, bid);
    mem.exec();
    tx.commit();
  }
  return listBots(db, uid, req);
}

Json::Value opRenameBot(sqlite3* db, const std::string& uid, const Json::Value& req,
                       std::vector<std::string>& recipients) {
  const auto gid = parseId(req.get("gid", "").asString());
  const auto bid = parseId(req.get("bid", "").asString());
  if (groupOwner(db, gid) != parseId(uid))
    throw std::invalid_argument("仅创建者可修改 AI 名称");
  const auto name = trim(req.get("name", "").asString());
  const int len = utf8Len(name);
  if (len < 1 || len > kBotNameMax || name.find_first_of("\r\n") != std::string::npos)
    throw std::invalid_argument("AI 名称需为 1-24 个字符，不能换行");

  const bool priv = isPrivateGroup(db, gid);
  std::string oldDisplayName, newDisplayName;
  Json::Value notice;
  {
    Tx tx(db);
    {
      Stmt oldSt(db, "SELECT display_name FROM named_bots WHERE gid=? AND bid=?");
      oldSt.bindInt64(1, gid);
      oldSt.bindInt64(2, bid);
      if (!oldSt.step()) throw std::invalid_argument("AI 不存在");
      oldDisplayName = oldSt.colText(0);
    }
    Stmt bot(db, "UPDATE bots SET name=? WHERE gid=? AND bid=?");
    bot.bindText(1, name);
    bot.bindInt64(2, gid);
    bot.bindInt64(3, bid);
    bot.exec();
    Stmt title(db, "UPDATE groups SET name=? WHERE gid=? AND private_ai=1");
    title.bindText(1, name);
    title.bindInt64(2, gid);
    title.exec();
    if (!priv) {
      Stmt newSt(db, "SELECT display_name FROM named_bots WHERE gid=? AND bid=?");
      newSt.bindInt64(1, gid);
      newSt.bindInt64(2, bid);
      if (newSt.step()) newDisplayName = newSt.colText(0);
      if (!newDisplayName.empty() && newDisplayName != oldDisplayName) {
        const std::string ownerName = getUser(db, uid).get("name", "").asString();
        notice = addGroupSystemNotice(
            db, gid,
            "「" + ownerName + "」将 AI「" + oldDisplayName + "」改名为「" + newDisplayName + "」",
            recipients);
      }
    }
    tx.commit();
  }
  Json::Value out = listBots(db, uid, req);
  if (!notice.isNull()) out["_notice"] = std::move(notice);
  return out;
}

Json::Value opDeletePrivateBot(sqlite3* db, const std::string& uid, const Json::Value& req) {
  const auto gid = parseId(req.get("gid","").asString());
  if (groupOwner(db,gid) != parseId(uid) || !isPrivateGroup(db,gid))
    throw std::invalid_argument("只能删除自己创建的私聊 AI");
  Tx tx(db);
  // Older clients could upload files to AI chats. Remove their chunks too.
  for (const char* sql : {
      "DELETE FROM file_parts WHERE fid IN (SELECT fid FROM files WHERE kind='group' AND target=?)",
      "DELETE FROM files WHERE kind='group' AND target=?",
      "DELETE FROM messages WHERE kind='group' AND target=?",
      "DELETE FROM read_state WHERE kind='group' AND target=?",
      "DELETE FROM bots WHERE gid=?",
      "DELETE FROM bot_memory WHERE gid=?",
      "DELETE FROM group_members WHERE gid=?",
      "DELETE FROM groups WHERE gid=? AND private_ai=1"}) {
    Stmt del(db,sql);
    del.bindInt64(1,gid);
    del.exec();
  }
  tx.commit();
  return Json::Value(Json::objectValue);
}

// botAvatar：仅群主（私密群即本人）可修改机器人头像。
Json::Value opBotAvatar(sqlite3* db, const std::string& uid, const Json::Value& req,
                       std::vector<std::string>& recipients) {
  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  sqlite3_int64 bid = parseId(req.get("bid", "").asString());
  if (groupOwner(db, gid) != me)
    throw std::invalid_argument("仅群主或本人可修改机器人头像");

  const std::string avatar = req.get("avatar", "").asString();
  validateAvatar(avatar);

  const bool priv = isPrivateGroup(db, gid);
  Json::Value notice;
  {
    Tx tx(db);
    std::string displayName;
    {
      Stmt st(db, "SELECT display_name FROM named_bots WHERE gid = ? AND bid = ?");
      st.bindInt64(1, gid);
      st.bindInt64(2, bid);
      if (!st.step()) throw std::invalid_argument("AI 不存在");
      displayName = st.colText(0);
    }
    Stmt upd(db, "UPDATE bots SET avatar = ? WHERE gid = ? AND bid = ?");
    upd.bindText(1, avatar);
    upd.bindInt64(2, gid);
    upd.bindInt64(3, bid);
    upd.exec();
    if (!priv) {
      const std::string ownerName = getUser(db, uid).get("name", "").asString();
      const std::string text = (avatar == "default")
                                   ? ("「" + ownerName + "」恢复了 AI「" + displayName + "」的默认头像")
                                   : ("「" + ownerName + "」更换了 AI「" + displayName + "」的头像");
      notice = addGroupSystemNotice(db, gid, text, recipients);
    }
    tx.commit();
  }
  Json::Value out = listBots(db, uid, req);
  if (!notice.isNull()) out["_notice"] = std::move(notice);
  return out;
}

// createPrivateBot：原子创建私密群（仅本人为成员）+ 唯一 AI，返回群与机器人列表。
Json::Value opCreatePrivateBot(sqlite3* db, const std::string& uid,
                               const Json::Value& req) {
  sqlite3_int64 me = parseId(uid);

  const std::string name = trim(req.get("name", "").asString());
  const int nameLen = utf8Len(name);
  if (nameLen < 1 || nameLen > kBotNameMax)
    throw std::invalid_argument("私密 AI 名称需为 1-24 字符");

  const std::string avatar = req.get("avatar", "").asString();
  validateAvatar(avatar);

  const std::string prompt = req.get("prompt", "").asString();
  const int promptLen = utf8Len(prompt);
  if (promptLen < 0 || promptLen > kPromptMax)
    throw std::invalid_argument("提示词不能超过 1500 字符");

  // cid 归属已由 gateway 校验，此处仅存空或已校验的配置 id。
  const std::string cid = req.get("cid", "").asString();

  sqlite3_int64 gid = 0;
  {
    Tx tx(db);
    {
      Stmt ins(db, "INSERT INTO groups(name, owner, private_ai) VALUES(?, ?, 1)");
      ins.bindText(1, name);
      ins.bindInt64(2, me);
      ins.exec();
      gid = sqlite3_last_insert_rowid(db);
    }
    {
      Stmt ins(db, "INSERT OR IGNORE INTO group_members(gid, uid) VALUES(?, ?)");
      ins.bindInt64(1, gid);
      ins.bindInt64(2, me);
      ins.exec();
    }
    {
      Stmt ins(db, "INSERT INTO bots(gid, name, avatar, prompt, cid) VALUES(?, ?, ?, ?, ?)");
      ins.bindInt64(1, gid);
      ins.bindText(2, name);
      ins.bindText(3, avatar);
      ins.bindText(4, prompt);
      ins.bindText(5, cid);
      ins.exec();
    }
    tx.commit();
  }

  Json::Value g;
  g["gid"] = std::to_string(gid);
  g["name"] = name;
  g["owner"] = std::to_string(me);
  g["privateAI"] = true;

  Json::Value listReq = req;
  listReq["gid"] = std::to_string(gid);

  Json::Value out;
  out["group"] = std::move(g);
  out["bots"] = listBots(db, uid, listReq)["bots"];
  return out;
}

Json::Value opAskBot(sqlite3* db, const std::string& uid, const Json::Value& req,
                     std::vector<std::string>& recipients) {
  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  sqlite3_int64 bid = parseId(req.get("bid", "").asString());
  if (!isMember(db, gid, me)) throw std::invalid_argument("非群成员，无法提问");

  const bool priv = isPrivateGroup(db, gid);
  const sqlite3_int64 owner = groupOwner(db, gid);

  std::string name, avatar, prompt, cid;
  {
    Stmt st(db, "SELECT display_name, avatar, prompt, cid FROM named_bots WHERE gid = ? AND bid = ?");
    st.bindInt64(1, gid);
    st.bindInt64(2, bid);
    if (!st.step()) throw std::invalid_argument("机器人不存在");
    name = st.colText(0);
    avatar = st.colText(1);
    prompt = st.colText(2);
    cid = st.colText(3);
  }

  if (req.isMember("retryMid")) {
    const auto mid = parseId(req["retryMid"].asString());
    Stmt q(db,"SELECT m.text,r.prefix,r.image,m.name,c.name,substr(c.text,1,150),m.sender,r.prompt FROM bot_requests r "
              "JOIN messages m ON m.mid=r.mid LEFT JOIN message_quotes x ON x.mid=m.mid "
              "LEFT JOIN messages c ON c.mid=x.quote_mid AND c.sender<>0 "
              "WHERE r.mid=? AND r.bid=? AND (m.sender=? OR ?=?) AND m.recalled=0 AND m.kind='group' AND m.target=?");
    q.bindInt64(1,mid); q.bindInt64(2,bid); q.bindInt64(3,me); q.bindInt64(4,me); q.bindInt64(5,owner); q.bindInt64(6,gid);
    if (!q.step()) throw std::invalid_argument("该提问无法重新生成");
    Json::Value out;
    auto& m=out["message"];
    m["mid"]=std::to_string(mid); m["name"]=q.colText(3); m["from"]=std::to_string(q.colInt64(6));
    if (!q.colText(4).empty()) {
      m["quote"]["name"]=q.colText(4);
      m["quote"]["text"]=q.colText(5);
    }
    out["retryText"]=q.colText(0).substr(q.colInt64(1));
    out["imageFid"]=q.colText(2);
    out["prompt"]=q.colText(7); out["botName"]=name; out["cid"]=cid; out["owner"]=std::to_string(owner);
    Stmt users(db,"SELECT uid FROM group_members WHERE gid=?");
    users.bindInt64(1,gid);
    while(users.step()) recipients.push_back(std::to_string(users.colInt64(0)));
    return out;
  }

  const std::string imageFid = trim(req.get("imageFid", "").asString());
  if (!imageFid.empty() && !isDigits(imageFid))
    throw std::invalid_argument("图片参数格式错误");

  std::string text = req.get("text", "").asString();
  if (trim(text).empty() && !imageFid.empty())
    text = "请查看并分析这张图片";
  const int len = utf8Len(text);
  if (len < 1 || len > kTextMaxLen)
    throw std::invalid_argument("提问内容需为 1-2000 字符");

  // 提问复用 chat 的 send：普通群以 "@名字 " 开头，私密群不带前缀。
  Json::Value sendReq;
  sendReq["op"] = "send";
  if(req.isMember("replyTo")) sendReq["replyTo"]=req["replyTo"];
  sendReq["kind"] = "group";
  sendReq["target"] = std::to_string(gid);
  sendReq["text"] = priv ? text : ("@" + name + " " + text);
  Json::Value sent = chat(db, uid, sendReq, recipients);
  // Snapshot the memory boundary and summary, not the raw conversation or keys.
  Stmt link(db,"INSERT INTO bot_requests SELECT ?1,?2,?3,?4,?5,"
               "coalesce(b.summary,''),coalesce(b.summarized_until_mid,0),coalesce(b.clear_after_mid,0) "
               "FROM (SELECT 1) LEFT JOIN bot_memory b ON b.gid=?6 AND b.bid=?2");
  link.bindInt64(1,parseId(sent["message"]["mid"].asString()));
  link.bindInt64(2,bid); link.bindInt64(3,priv?0:name.size()+2);
  link.bindText(4,imageFid); link.bindText(5,prompt); link.bindInt64(6,gid); link.exec();
  sent["message"]["botId"]=std::to_string(bid);

  Json::Value out;
  out["message"] = sent["message"];
  out["prompt"] = prompt;  // 仅供 gateway 内部使用，绝不下发
  out["botName"] = name;
  out["botAvatar"] = avatar;
  out["cid"] = cid;                          // 内部字段：gateway 解析后剥离
  out["owner"] = std::to_string(owner);      // 内部字段：群主 uid，供 gateway 校验配置归属
  out["imageFid"] = imageFid;                // 内部字段：gateway 解析后剥离
  return out;
}

}  // namespace

void linkQuestions(sqlite3* db, Json::Value& rows) {
  for (auto& m:rows) {
    if (m["kind"]!="group" || m.get("recalled",false).asBool()) continue;
    Stmt state(db,"SELECT stopped FROM bot_answers WHERE mid=?");
    state.bindInt64(1,parseId(m["mid"].asString()));
    if(state.step()) m["stopped"]=bool(state.colInt64(0));
    Stmt q(db,"SELECT r.mid,r.bid,s.sender FROM bot_requests r JOIN messages s ON s.mid=r.mid "
              "WHERE r.mid=COALESCE((SELECT question FROM bot_answers WHERE mid=?),?) AND s.sender>0 AND s.recalled=0");
    auto id=parseId(m["mid"].asString());
    q.bindInt64(1,id); q.bindInt64(2,id);
    if(q.step()){
      m["botId"]=std::to_string(q.colInt64(1));
      m["asker"]=std::to_string(q.colInt64(2));
      if(id!=q.colInt64(0)) m["questionMid"]=std::to_string(q.colInt64(0));
    }
  }
}

void initBots(sqlite3* db) {
  const char* sqls[] = {
      "CREATE TABLE IF NOT EXISTS bot_requests(mid INTEGER PRIMARY KEY REFERENCES messages(mid) ON DELETE CASCADE,"
      "bid INTEGER NOT NULL,prefix INTEGER NOT NULL,image TEXT NOT NULL,prompt TEXT NOT NULL,"
      "summary TEXT NOT NULL,summarized_until_mid INTEGER NOT NULL,clear_after_mid INTEGER NOT NULL);",
      "CREATE TABLE IF NOT EXISTS bot_answers(mid INTEGER PRIMARY KEY REFERENCES messages(mid) ON DELETE CASCADE,"
      "question INTEGER NOT NULL REFERENCES bot_requests(mid) ON DELETE CASCADE,stopped INTEGER NOT NULL);",
      "CREATE TABLE IF NOT EXISTS bots ("
      "bid INTEGER PRIMARY KEY AUTOINCREMENT,"
      "gid INTEGER NOT NULL,"
      "name TEXT NOT NULL,"
      "avatar TEXT NOT NULL,"
      "prompt TEXT NOT NULL,"
      "cid TEXT NOT NULL DEFAULT ''"
      ");",
      "CREATE INDEX IF NOT EXISTS idx_bots_gid ON bots(gid);",
      // Keep retired numbers reserved so older mentions never refer to a new bot.
      "CREATE TABLE IF NOT EXISTS bot_numbers(bid INTEGER PRIMARY KEY,gid INTEGER NOT NULL,num INTEGER NOT NULL,UNIQUE(gid,num));",
      "INSERT OR IGNORE INTO bot_numbers(bid,gid,num) SELECT bid,gid,row_number() OVER(PARTITION BY gid ORDER BY bid) "
      "FROM bots WHERE gid IN (SELECT gid FROM groups WHERE private_ai=0);",
      "CREATE TRIGGER IF NOT EXISTS number_group_bot AFTER INSERT ON bots "
      "WHEN (SELECT private_ai FROM groups WHERE gid=new.gid)=0 BEGIN "
      "INSERT INTO bot_numbers(bid,gid,num) SELECT new.bid,new.gid,COALESCE(MAX(num),0)+1 FROM bot_numbers WHERE gid=new.gid; END;",
      "DROP VIEW IF EXISTS named_bots;",
      "CREATE VIEW named_bots AS SELECT b.*,CASE WHEN n.num IS NULL THEN b.name "
      "ELSE b.name || ' #' || n.num END AS display_name FROM bots b LEFT JOIN bot_numbers n ON n.bid=b.bid;",
      nullptr};

  for (int i = 0; sqls[i]; ++i) {
    char* err = nullptr;
    if (sqlite3_exec(db, sqls[i], nullptr, nullptr, &err) != SQLITE_OK) {
      std::string m = err ? err : "初始化机器人模块失败";
      sqlite3_free(err);
      throw std::runtime_error(m);
    }
  }

  // 兼容旧库：若 bots 表缺少 cid 列则补上（幂等）。
  {
    bool hasCid = false;
    Stmt st(db, "PRAGMA table_info(bots)");
    while (st.step()) {
      if (st.colText(1) == "cid") { hasCid = true; break; }
    }
    if (!hasCid) {
      char* err = nullptr;
      if (sqlite3_exec(db, "ALTER TABLE bots ADD COLUMN cid TEXT NOT NULL DEFAULT ''",
                       nullptr, nullptr, &err) != SQLITE_OK) {
        std::string m = err ? err : "初始化机器人模块失败";
        sqlite3_free(err);
        throw std::runtime_error(m);
      }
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
  if (op == "renameBot") return opRenameBot(db, uid, req, recipients);
  if (op == "deletePrivateBot") return opDeletePrivateBot(db, uid, req);
  if (op == "botAvatar") return opBotAvatar(db, uid, req, recipients);
  if (op == "createPrivateBot") return opCreatePrivateBot(db, uid, req);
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
    Stmt st(db, "SELECT display_name, avatar, COALESCE((SELECT CASE WHEN provider='doubao' AND lower(model) LIKE 'kimi%' THEN 'kimi' WHEN provider='doubao' AND (lower(model) LIKE 'glm%' OR lower(model) LIKE 'chatglm%') THEN 'glm' WHEN provider='doubao' AND lower(model) NOT LIKE 'doubao-%' THEN 'ark' ELSE provider END FROM configs WHERE configs.cid=bots.cid),'deepseek') FROM named_bots bots WHERE gid = ? AND bid = ?");
    st.bindInt64(1, gid);
    st.bindInt64(2, bid);
    if (!st.step()) throw std::invalid_argument("机器人不存在");
    name = st.colText(0);
    avatar = st.colText(1);
    if (avatar == "default") avatar = "provider:" + st.colText(2);
  }

  std::string text = trim(answer);
  if (text.empty()) throw std::invalid_argument("机器人回复为空");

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
    Stmt link(db,"INSERT INTO bot_answers VALUES(?,?,?)");
    link.bindInt64(1,mid);
    link.bindInt64(2,parseId(req["questionMid"].asString()));
    link.bindInt64(3,req["stopped"].asBool());
    link.exec();
    tx.commit();
  }

  Json::Value message;
  message["stopped"]=req["stopped"];
  message["asker"]=req["asker"];
  message["botId"]=std::to_string(bid);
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
