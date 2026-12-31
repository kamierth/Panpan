// RelayChat 轻聊 V2 —— chat 分工文件
// 仅实现 server/v2/chat.h 中的 relay::initChat / relay::chat。
//
// 设计要点（对应 V2.md 的 chat 分工）：
//   * namespace relay；用户信息一律经 accounts.h 的 getUser 获取，不直接读 users 表。
//   * 表：groups(gid AUTOINCREMENT，自 200001 起)、group_members、
//     messages(mid 全局递增数字字符串)。uid/gid/mid 均为十进制字符串。
//   * create/join/send 走事务；查询走索引与参数绑定。
//   * 业务错误抛 std::invalid_argument(中文)，数据库等异常抛 std::runtime_error。
//   * 本模块运行于 gateway 独占的后台串行线程，不自行开线程。

#include "chat.h"

#include "accounts.h"

#include <json/json.h>
#include <sqlite3.h>

#include <algorithm>
#include <chrono>
#include <optional>
#include <cstdint>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace relay {
namespace {

constexpr int kNameMaxLen = 24;
constexpr int kTextMaxLen = 2000;
constexpr int kHistoryDefault = 50;
constexpr int kQuotePreviewChars = 150;
constexpr std::size_t kAvatarMax = 16000;
constexpr const char* kAvatarPrefix = "data:image/jpeg;base64,";

void validateGroupAvatar(const std::string& a) {
  if (a == "default") return;
  static const std::string prefix = kAvatarPrefix;
  if (a.size() > kAvatarMax || a.compare(0, prefix.size(), prefix) != 0)
    throw std::invalid_argument(
        "头像须为 default 或 data:image/jpeg;base64,... 且不超过 16000 字符");
}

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

// 截取 UTF-8 前 maxChars 个码点，不跨码点切断；文本已在发送时校验为合法 UTF-8。
std::string truncateUtf8(const std::string& s, int maxChars) {
  std::size_t i = 0;
  int n = 0;
  const std::size_t len = s.size();
  while (i < len && n < maxChars) {
    const unsigned char c = static_cast<unsigned char>(s[i]);
    std::size_t w = 1;
    if (c >= 0xF0) w = 4;
    else if (c >= 0xE0) w = 3;
    else if (c >= 0xC0) w = 2;
    else if (c >= 0x80) break;
    if (i + w > len) break;
    i += w;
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

// ---------- 内部查询 ----------

Json::Value getGroup(sqlite3* db, sqlite3_int64 gid) {
  Stmt st(db, "SELECT gid, name, owner, private_ai, avatar FROM groups WHERE gid = ?");
  st.bindInt64(1, gid);
  if (!st.step()) throw std::invalid_argument("群不存在");
  Json::Value g;
  g["gid"] = std::to_string(st.colInt64(0));
  g["name"] = st.colText(1);
  g["owner"] = std::to_string(st.colInt64(2));
  g["privateAI"] = st.colInt64(3) == 1;
  g["avatar"] = st.colText(4);
  return g;
}

// private_ai=1 的私聊 AI 群仅主人可访问；非主人抛业务错误。返回该群是否为私聊 AI 群。
bool requirePrivateAiOwner(sqlite3* db, sqlite3_int64 gid, sqlite3_int64 me) {
  Stmt st(db, "SELECT private_ai, owner FROM groups WHERE gid = ?");
  st.bindInt64(1, gid);
  if (!st.step()) throw std::invalid_argument("群不存在");
  const bool privateAi = st.colInt64(0) == 1;
  if (privateAi && st.colInt64(1) != me)
    throw std::invalid_argument("仅主人可访问");
  return privateAi;
}

bool isMember(sqlite3* db, sqlite3_int64 gid, sqlite3_int64 uid) {
  Stmt st(db, "SELECT 1 FROM group_members WHERE gid = ? AND uid = ?");
  st.bindInt64(1, gid);
  st.bindInt64(2, uid);
  return st.step();
}

// 操作前全体成员 uid 字符串列表（升序），供 gateway 推送 membershipChanged。
std::vector<std::string> memberUidStrings(sqlite3* db, sqlite3_int64 gid) {
  std::vector<std::string> uids;
  Stmt st(db, "SELECT uid FROM group_members WHERE gid = ? ORDER BY uid");
  st.bindInt64(1, gid);
  while (st.step()) uids.push_back(std::to_string(st.colInt64(0)));
  return uids;
}

// 成员列表：只取 uid，逐个经 accounts 的 getUser 还原 User，避免直接读 users 表。
Json::Value membersOf(sqlite3* db, sqlite3_int64 gid) {
  std::vector<std::string> uids;
  {
    Stmt st(db, "SELECT uid FROM group_members WHERE gid = ? ORDER BY uid");
    st.bindInt64(1, gid);
    while (st.step()) uids.push_back(std::to_string(st.colInt64(0)));
  }
  Json::Value arr(Json::arrayValue);
  for (const auto& u : uids) arr.append(getUser(db, u));
  return arr;
}

// 构建引用预览对象 {mid,from,name,text,image,fid}：text 截断为 kQuotePreviewChars 码点，
// image/fid 从 files 表读取（仅已完成的图片附件）。被引用消息须已通过同会话校验。
Json::Value buildQuote(sqlite3* db, sqlite3_int64 quoteMid) {
  Json::Value q;
  q["mid"] = std::to_string(quoteMid);
  q["from"] = "0";
  q["name"] = "";
  q["text"] = "";
  q["image"] = false;
  q["fid"] = "";
  {
    Stmt st(db, "SELECT sender, name, text FROM messages WHERE mid = ?");
    st.bindInt64(1, quoteMid);
    if (!st.step()) throw std::invalid_argument("引用的消息不存在");
    q["from"] = std::to_string(st.colInt64(0));
    q["name"] = st.colText(1);
    q["text"] = truncateUtf8(st.colText(2), kQuotePreviewChars);
  }
  {
    Stmt st(db, "SELECT fid,size FROM files WHERE mid = ? AND state = 1 AND image = 1 LIMIT 1");
    st.bindInt64(1, quoteMid);
    if (st.step()) {
      q["image"] = true;
      q["size"] = static_cast<Json::Int64>(st.colInt64(1));
      q["fid"] = std::to_string(st.colInt64(0));
    }
  }
  return q;
}

// Apply membership filters and pagination before joining presentation metadata.
// Both recent history and a search jump use this projection.
std::string historyQuery(const std::string& page, bool newer) {
  return "WITH page AS (" + page + R"SQL()
    SELECT m.mid,m.kind,m.target,m.sender,
           CASE WHEN m.recalled THEN m.name ELSE COALESCE(u.name,b.display_name,m.name) END,
           COALESCE(u.avatar,b.avatar,m.avatar),m.text,m.ts,m.recalled,
           b.bid,CASE WHEN c.provider='doubao' AND lower(c.model) LIKE 'kimi%' THEN 'kimi'
                      WHEN c.provider='doubao' AND lower(c.model) LIKE 'glm%' THEN 'glm'
                      WHEN c.provider='doubao' AND lower(c.model) NOT LIKE 'doubao-%' THEN 'ark'
                      ELSE COALESCE(c.provider,'deepseek') END,
           f.fid,f.name,f.size,f.image,
           q.mid,q.sender,q.name,substr(q.text,1,)SQL" + std::to_string(kQuotePreviewChars) + R"SQL(),pic.fid,pic.size,
           a.mid,a.stopped,r.mid,r.bid,ask.sender
    FROM page m
    LEFT JOIN users u ON m.sender>0 AND u.uid=m.sender
    LEFT JOIN named_bots b ON m.sender<0 AND b.bid=-m.sender AND b.gid=m.target
    LEFT JOIN configs c ON c.cid=b.cid
    LEFT JOIN files f ON f.mid=m.mid AND f.state=1
    LEFT JOIN message_quotes x ON x.mid=m.mid
    LEFT JOIN messages q ON q.mid=x.quote_mid AND q.recalled=0
    LEFT JOIN files pic ON pic.mid=q.mid AND pic.image=1 AND pic.state=1
    LEFT JOIN bot_answers a ON a.mid=m.mid
    LEFT JOIN bot_requests r ON r.mid=COALESCE(a.question,m.mid)
    LEFT JOIN messages ask ON ask.mid=r.mid AND ask.sender>0 AND ask.recalled=0
    ORDER BY m.mid )SQL" + (newer ? "ASC" : "DESC");
}

Json::Value rowToMessage(Stmt& st) {
  auto id=[&](int col){return std::to_string(st.colInt64(col));};
  Json::Value m;
  m["mid"]=id(0);
  m["kind"]=st.colText(1);
  m["target"]=id(2);
  m["from"]=id(3);
  m["name"]=st.colText(4);
  m["text"]=st.colText(6);
  m["ts"]=static_cast<Json::Int64>(st.colInt64(7));
  if(st.colInt64(8)){
    m["recalled"]=true;
    m["avatar"]="default";
    return m;
  }
  auto avatar=st.colText(5);
  if(st.colInt64(9) && avatar=="default") avatar="provider:"+st.colText(10);
  m["avatar"]=avatar;
  if(st.colInt64(11)){
    auto& file=m["file"];
    file["fid"]=id(11);
    file["name"]=st.colText(12);
    file["size"]=static_cast<Json::Int64>(st.colInt64(13));
    file["image"]=bool(st.colInt64(14));
  }
  if(st.colInt64(15)){
    auto& quote=m["quote"];
    quote["mid"]=id(15);
    quote["from"]=id(16);
    quote["name"]=st.colText(17);
    quote["text"]=st.colText(18);
    quote["image"]=bool(st.colInt64(19));
    quote["fid"]=st.colInt64(19)?id(19):"";
    if(st.colInt64(19)) quote["size"]=static_cast<Json::Int64>(st.colInt64(20));
  }
  if(st.colInt64(21)) m["stopped"]=bool(st.colInt64(22));
  if(st.colInt64(25)){
    m["botId"]=id(24);
    m["asker"]=id(25);
    if(st.colInt64(23)!=st.colInt64(0)) m["questionMid"]=id(23);
  }
  return m;
}

// ---------- 各操作 ----------

Json::Value opCreate(sqlite3* db, const std::string& uid, const Json::Value& req) {
  std::string name = trim(req.get("name", "").asString());
  int len = utf8Len(name);
  if (len < 1 || len > kNameMaxLen)
    throw std::invalid_argument("群名称需为 1-24 字符");

  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 gid = 0;
  {
    Tx tx(db);
    {
      Stmt ins(db, "INSERT INTO groups(name, owner) VALUES(?, ?)");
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
    tx.commit();
  }

  Json::Value g;
  g["gid"] = std::to_string(gid);
  g["name"] = name;
  g["owner"] = uid;
  g["avatar"] = "default";
  Json::Value out;
  out["group"] = g;
  return out;
}

Json::Value opRenameGroup(sqlite3* db, const std::string& uid,
                          const Json::Value& req,
                          std::vector<std::string>& recipients) {
  const sqlite3_int64 me = parseId(uid);
  const sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  Json::Value cur = getGroup(db, gid);
  if (cur.get("privateAI", false).asBool())
    throw std::invalid_argument("私聊 AI 群不支持修改群名称");
  if (parseId(cur["owner"].asString()) != me)
    throw std::invalid_argument("仅群主可修改群名称");

  const std::string name = trim(req.get("name", "").asString());
  const int len = utf8Len(name);
  if (len < 1 || len > kNameMaxLen || name.find_first_of("\r\n") != std::string::npos)
    throw std::invalid_argument("群名称需为 1-24 个字符，不能换行");

  const std::string oldName = cur["name"].asString();
  Json::Value notice;
  if (name != oldName) {
    const std::string ownerName = getUser(db, uid).get("name", "").asString();
    Tx tx(db);
    Stmt upd(db, "UPDATE groups SET name = ? WHERE gid = ? AND private_ai = 0");
    upd.bindText(1, name);
    upd.bindInt64(2, gid);
    upd.exec();
    notice = addGroupSystemNotice(
        db, gid, "群主「" + ownerName + "」将群名称修改为「" + name + "」", recipients);
    tx.commit();
  }

  Json::Value out;
  out["group"] = getGroup(db, gid);
  if (!notice.isNull()) out["_notice"] = std::move(notice);
  return out;
}

Json::Value opGroupAvatar(sqlite3* db, const std::string& uid,
                          const Json::Value& req,
                          std::vector<std::string>& recipients) {
  const sqlite3_int64 me = parseId(uid);
  const sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  Json::Value cur = getGroup(db, gid);
  if (cur.get("privateAI", false).asBool())
    throw std::invalid_argument("私聊 AI 群不支持更换群头像");
  if (parseId(cur["owner"].asString()) != me)
    throw std::invalid_argument("仅群主可更换群头像");

  const std::string avatar = req.get("avatar", "").asString();
  validateGroupAvatar(avatar);

  const std::string ownerName = getUser(db, uid).get("name", "").asString();
  const std::string text = (avatar == "default")
                               ? ("群主「" + ownerName + "」恢复了默认群头像")
                               : ("群主「" + ownerName + "」更换了群头像");
  Json::Value notice;
  {
    Tx tx(db);
    Stmt upd(db, "UPDATE groups SET avatar = ? WHERE gid = ? AND private_ai = 0");
    upd.bindText(1, avatar);
    upd.bindInt64(2, gid);
    upd.exec();
    notice = addGroupSystemNotice(db, gid, text, recipients);
    tx.commit();
  }

  Json::Value out;
  out["group"] = getGroup(db, gid);
  out["_notice"] = std::move(notice);
  return out;
}

void saveRemoval(sqlite3* db, sqlite3_int64 uid, sqlite3_int64 gid, const std::string& name,
                 const std::string& action, const std::string& stamp) {
  Stmt st(db,"INSERT OR REPLACE INTO group_alerts VALUES(?,?,?,?,?)");
  st.bindInt64(1,uid); st.bindInt64(2,gid); st.bindText(3,name);
  st.bindText(4,action); st.bindText(5,stamp); st.exec();
}

Json::Value opJoin(sqlite3* db, const std::string& uid, const Json::Value& req,
                   std::vector<std::string>& recipients) {
  Json::Value out;
  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  Json::Value g = getGroup(db, gid);  // 不存在抛业务错误
  if (g.get("privateAI", false).asBool())
    throw std::invalid_argument("私聊 AI 群不可加入");
  {
    Tx tx(db);
    Stmt ins(db, "INSERT OR IGNORE INTO group_members(gid, uid) VALUES(?, ?)");
    ins.bindInt64(1, gid);
    ins.bindInt64(2, me);
    ins.exec();
    if (sqlite3_changes(db)) {
      Stmt initial(db, "INSERT OR IGNORE INTO read_state SELECT ?,'group',?,COALESCE(MAX(mid),0) "
                       "FROM messages WHERE kind='group' AND target=?");
      initial.bindInt64(1,me);
      initial.bindInt64(2,gid);
      initial.bindInt64(3,gid);
      initial.exec();
      Stmt clear(db,"DELETE FROM group_alerts WHERE uid=? AND gid=?");
      clear.bindInt64(1,me); clear.bindInt64(2,gid); clear.exec();
      out["_notice"] = addGroupSystemNotice(db,gid,"「"+getUser(db,uid)["name"].asString()+"」加入了群聊",recipients);
    }
    tx.commit();
  }
  out["group"] = g;
  return out;
}

Json::Value opGroup(sqlite3* db, const std::string& uid, const Json::Value& req) {
  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  const bool privateAi = requirePrivateAiOwner(db, gid, me);
  if (!privateAi && !isMember(db, gid, me)) throw std::invalid_argument("非群成员");
  Json::Value out;
  out["group"] = getGroup(db, gid);
  out["members"] = membersOf(db, gid);
  return out;
}

// 权限分别验证，退出和移出共用同一条清理路径。
Json::Value removeMember(sqlite3* db, const std::string& uid, const Json::Value& req,
                         std::vector<std::string>& recipients) {
  const auto me = parseId(uid);
  const auto gid = parseId(req.get("gid", "").asString());
  const bool leaving = req["op"] == "leaveGroup";
  const auto victim = leaving ? me : parseId(req.get("uid", "").asString());
  const auto group = getGroup(db, gid);
  const auto owner = parseId(group["owner"].asString());
  if (group.get("privateAI", false).asBool())
    throw std::invalid_argument("私聊 AI 不支持管理成员");
  if (!leaving && owner != me)
    throw std::invalid_argument("仅群主可移出成员");
  if (victim == owner)
    throw std::invalid_argument("群主不能退出或移出自己，请解散群聊");
  if (!isMember(db, gid, victim))
    throw std::invalid_argument("该成员不在群内");

  recipients = memberUidStrings(db, gid);
  Tx tx(db);
  for (const auto sql : {
      "DELETE FROM group_members WHERE uid=? AND gid=?",
      "DELETE FROM read_state WHERE uid=? AND kind='group' AND target=?",
      "DELETE FROM hidden_sessions WHERE uid=? AND kind='group' AND target=?"}) {
    Stmt del(db, sql);
    del.bindInt64(1, victim);
    del.bindInt64(2, gid);
    del.exec();
  }
  const auto name = getUser(db, std::to_string(victim))["name"].asString();
  const auto text = leaving ? "「" + name + "」退出了群聊"
                            : "群主「" + getUser(db, uid)["name"].asString() + "」将「" + name + "」移出了群聊";
  std::vector<std::string> remaining;
  Json::Value out;
  out["_notice"] = addGroupSystemNotice(db, gid, text, remaining);
  out["groupName"] = group["name"];
  if (!leaving) {
    out["stamp"] = std::to_string(nowMs());
    saveRemoval(db,victim,gid,group["name"].asString(),"kickMember",out["stamp"].asString());
  }
  tx.commit();
  out["gid"] = std::to_string(gid);
  out["removed"].append(Json::Value(std::to_string(victim)));
  return out;
}

// 群主解散群聊：事务内清理该群全部关联数据，但绝不删除用户或配置。
Json::Value opDissolveGroup(sqlite3* db, const std::string& uid, const Json::Value& req,
                            std::vector<std::string>& recipients) {
  const sqlite3_int64 me = parseId(uid);
  const sqlite3_int64 gid = parseId(req.get("gid", "").asString());

  Json::Value cur = getGroup(db, gid);
  if (cur.get("privateAI", false).asBool())
    throw std::invalid_argument("私聊 AI 群不支持解散");
  if (parseId(cur["owner"].asString()) != me)
    throw std::invalid_argument("仅群主可解散群聊");

  recipients = memberUidStrings(db, gid);  // 操作前全体成员

  const auto stamp = std::to_string(nowMs());
  {
    Tx tx(db);
    for (const auto& u : recipients)
      saveRemoval(db,parseId(u),gid,cur["name"].asString(),"dissolveGroup",stamp);
    // 先删文件分块与台账，再删消息；消息删除经外键级联清理
    // message_quotes / bot_requests / bot_answers（bot_answers 同时引用
    // messages.mid 与 bot_requests.mid，均由 ON DELETE CASCADE 处理）。
    for (const char* sql : {
        "DELETE FROM file_parts WHERE fid IN (SELECT fid FROM files WHERE kind='group' AND target=?)",
        "DELETE FROM files WHERE kind='group' AND target=?",
        "DELETE FROM messages WHERE kind='group' AND target=?",
        "DELETE FROM read_state WHERE kind='group' AND target=?",
        "DELETE FROM hidden_sessions WHERE kind='group' AND target=?",
        "DELETE FROM bot_memory WHERE gid=?",
        "DELETE FROM bot_numbers WHERE gid=?",
        "DELETE FROM bots WHERE gid=?",
        "DELETE FROM group_members WHERE gid=?",
        "DELETE FROM groups WHERE gid=? AND private_ai=0"}) {
      Stmt del(db, sql);
      del.bindInt64(1, gid);
      del.exec();
    }
    tx.commit();
  }

  Json::Value out;
  out["gid"] = std::to_string(gid);
  Json::Value removed(Json::arrayValue);
  out["groupName"] = cur["name"];
  out["stamp"] = stamp;
  for (const auto& u : recipients) removed.append(Json::Value(u));
  out["removed"] = std::move(removed);
  return out;
}

// Removing a conversation affects one user's list only. New traffic reopens it.
Json::Value opVisibility(sqlite3* db, const std::string& uid, const Json::Value& req) {
  const auto me = parseId(uid);
  const auto target = parseId(req.get("target","").asString());
  const auto kind = req.get("kind","").asString();
  if (kind == "group") {
    if (!isMember(db,target,me) || getGroup(db,target)["privateAI"].asBool())
      throw std::invalid_argument("请选择普通群聊");
  } else if (kind == "dm") {
    getUser(db,std::to_string(target));
  } else throw std::invalid_argument("无效会话");

  if (req["op"].asString()=="restoreSession") {
    Stmt show(db,"DELETE FROM hidden_sessions WHERE uid=? AND kind=? AND target=?");
    show.bindInt64(1,me);
    show.bindText(2,kind);
    show.bindInt64(3,target);
    show.exec();
  } else {
    Tx tx(db);
    for (const char* sql : {
        "INSERT OR REPLACE INTO hidden_sessions SELECT ?,?,?,COALESCE(MAX(mid),0) FROM messages",
        "INSERT OR REPLACE INTO read_state SELECT ?,?,?,COALESCE(MAX(mid),0) FROM messages"}) {
      Stmt hide(db,sql);
      hide.bindInt64(1,me);
      hide.bindText(2,kind);
      hide.bindInt64(3,target);
      hide.exec();
    }
    tx.commit();
  }
  return Json::Value(Json::objectValue);
}

Json::Value opMarkRead(sqlite3* db, const std::string& uid, const Json::Value& req) {
  const auto me = parseId(uid);
  const auto target = parseId(req.get("target","").asString());
  const auto mid = parseId(req.get("mid","").asString());
  const auto kind = req.get("kind","").asString();
  if (kind != "group" && kind != "dm") throw std::invalid_argument("无效会话");
  if (kind == "group" && !isMember(db,target,me)) throw std::invalid_argument("非群成员");
  Stmt check(db, "SELECT 1 FROM messages WHERE mid=?1 AND kind=?2 AND "
                 "((kind='group' AND target=?3) OR (kind='dm' AND "
                 "((sender=?4 AND target=?3) OR (sender=?3 AND target=?4))))");
  check.bindInt64(1,mid);
  check.bindText(2,kind);
  check.bindInt64(3,target);
  check.bindInt64(4,me);
  if (!check.step()) throw std::invalid_argument("消息不属于该会话");
  Stmt save(db, "INSERT INTO read_state VALUES(?,?,?,?) ON CONFLICT(uid,kind,target) "
                "DO UPDATE SET last_mid=excluded.last_mid WHERE excluded.last_mid>last_mid");
  save.bindInt64(1,me);
  save.bindText(2,kind);
  save.bindInt64(3,target);
  save.bindInt64(4,mid);
  save.exec();
  return Json::Value(Json::objectValue);
}

Json::Value opList(sqlite3* db, const std::string& uid) {
  sqlite3_int64 me = parseId(uid);

  auto hidden = [&](Stmt& row, const std::string& kind) {
    Stmt check(db,"SELECT 1 FROM hidden_sessions WHERE uid=? AND kind=? AND target=? AND last_mid>=?");
    check.bindInt64(1,me);
    check.bindText(2,kind);
    check.bindInt64(3,row.colInt64(0));
    check.bindInt64(4,row.colInt64(1));
    return check.step();
  };
  // Return one short preview per conversation. Full history is fetched on selection.
  auto preview = [&](Json::Value& item, Stmt& st, bool group) {
    item["unread"] = 0;
    if (st.colInt64(1) == 0) return;
    Stmt pos(db,"SELECT last_mid FROM read_state WHERE (uid=? AND kind=? AND target=?) "
                "OR (uid=0 AND kind='migration' AND target=0) ORDER BY uid DESC LIMIT 1");
    pos.bindInt64(1,me);
    pos.bindText(2,group?"group":"dm");
    pos.bindInt64(3,st.colInt64(0));
    if (pos.step() && pos.colInt64(0)<st.colInt64(1)) {
      Stmt count(db, group ?
        "SELECT count(*) FROM messages WHERE kind='group' AND target=? AND sender<>? AND sender<>0 AND recalled=0 AND mid>?" :
        "SELECT count(*) FROM messages WHERE kind='dm' AND sender=? AND target=? AND recalled=0 AND mid>?");
      count.bindInt64(1,st.colInt64(0));
      count.bindInt64(2,me);
      count.bindInt64(3,pos.colInt64(0));
      if (count.step()) item["unread"]=static_cast<Json::Int64>(count.colInt64(0));
    }
    item["lastMid"] = std::to_string(st.colInt64(1));
    item["lastText"] = st.colText(2);
    item["lastTs"] = static_cast<Json::Int64>(st.colInt64(3));
  };
  Json::Value groups(Json::arrayValue), peers(Json::arrayValue);
  {
    Stmt st(db,
      "SELECT g.gid, m.mid, substr(m.text,1,120), m.ts FROM group_members g "
      "LEFT JOIN messages m ON m.mid=(SELECT MAX(mid) FROM messages "
      "WHERE kind='group' AND target=g.gid) WHERE g.uid=? ORDER BY g.gid");
    st.bindInt64(1,me);
    while (st.step()) {
      if (hidden(st,"group")) continue;
      auto item = getGroup(db,st.colInt64(0));
      preview(item,st,true);
      groups.append(item);
    }
  }
  {
    Stmt st(db,
      "WITH latest AS (SELECT CASE WHEN sender=?1 THEN target ELSE sender END peer, "
      "MAX(mid) last_id FROM messages WHERE kind='dm' AND (sender=?1 OR target=?1) GROUP BY 1) "
      "SELECT peer,m.mid,substr(m.text,1,120),m.ts FROM latest JOIN messages m ON m.mid=last_id ORDER BY peer");
    st.bindInt64(1,me);
    while (st.step()) {
      if (hidden(st,"dm")) continue;
      auto item = getUser(db,std::to_string(st.colInt64(0)));
      preview(item,st,false);
      peers.append(item);
    }
  }

  Json::Value out;
  out["groups"] = groups;
  out["peers"] = peers;
  Stmt alerts(db,"SELECT gid,name,action,stamp FROM group_alerts WHERE uid=? ORDER BY stamp");
  alerts.bindInt64(1,me);
  while (alerts.step()) {
    Json::Value a;
    a["gid"]=alerts.colText(0); a["groupName"]=alerts.colText(1);
    a["action"]=alerts.colText(2); a["stamp"]=alerts.colText(3);
    out["alerts"].append(a);
  }
  return out;
}

Json::Value opSend(sqlite3* db, const std::string& uid, const Json::Value& req,
                   std::vector<std::string>& recipients) {
  const std::string kind = req.get("kind", "").asString();
  const std::string targetStr = req.get("target", "").asString();
  const std::string text = req.get("text", "").asString();

  if (kind != "dm" && kind != "group")
    throw std::invalid_argument("kind 必须为 dm 或 group");
  int len = utf8Len(text);
  if (len < 1 || len > kTextMaxLen)
    throw std::invalid_argument("消息长度需为 1-2000 字符");

  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 target = parseId(targetStr);
  const std::string targetCanon = std::to_string(target);

  const std::string replyTo = req.get("replyTo", "").asString();
  sqlite3_int64 quoteMid = 0;
  const bool hasQuote = !replyTo.empty();
  if (hasQuote) {
    quoteMid = parseId(replyTo);
    Stmt q(db, kind == "dm"
                 ? "SELECT 1 FROM messages WHERE mid = ? AND recalled=0 AND kind = 'dm' AND "
                   "((sender = ? AND target = ?) OR (sender = ? AND target = ?))"
                 : "SELECT 1 FROM messages WHERE mid = ? AND recalled=0 AND kind = 'group' AND target = ?");
    q.bindInt64(1, quoteMid);
    if (kind == "dm") {
      q.bindInt64(2, me);
      q.bindInt64(3, target);
      q.bindInt64(4, target);
      q.bindInt64(5, me);
    } else {
      q.bindInt64(2, target);
    }
    if (!q.step()) throw std::invalid_argument("引用的消息不存在或不属于该会话");
  }

  Json::Value meUser = getUser(db, uid);
  const std::string senderName = meUser.get("name", "").asString();
  const std::string senderAvatar = meUser.get("avatar", "").asString();

  std::vector<std::string> tos;
  if (kind == "dm") {
    if (target == me) throw std::invalid_argument("不能向自己发信");
    getUser(db, targetCanon);  // 校验对方存在，不存在抛业务错误
    tos.push_back(uid);
    tos.push_back(targetCanon);
  } else {
    const bool privateAi = requirePrivateAiOwner(db, target, me);
    if (!privateAi && !isMember(db, target, me))
      throw std::invalid_argument("非群成员，无法发言");
    Stmt st(db, "SELECT uid FROM group_members WHERE gid = ? ORDER BY uid");
    st.bindInt64(1, target);
    while (st.step()) tos.push_back(std::to_string(st.colInt64(0)));
  }

  const std::int64_t ts = nowMs();
  sqlite3_int64 mid = 0;
  // Keep both inserts atomic when not already in a gateway batch.
  std::optional<Tx> quoted;
  if (hasQuote && sqlite3_get_autocommit(db)) quoted.emplace(db);
  {
    Stmt ins(db,
             "INSERT INTO messages(kind, target, sender, name, avatar, text, ts) "
             "VALUES(?, ?, ?, ?, ?, ?, ?)");
    ins.bindText(1, kind);
    ins.bindInt64(2, target);
    ins.bindInt64(3, me);
    ins.bindText(4, senderName);
    ins.bindText(5, senderAvatar);
    ins.bindText(6, text);
    ins.bindInt64(7, ts);
    ins.exec();
    mid = sqlite3_last_insert_rowid(db);
  }

  if (hasQuote) {
    Stmt ins(db, "INSERT INTO message_quotes(mid, quote_mid) VALUES(?, ?)");
    ins.bindInt64(1, mid);
    ins.bindInt64(2, quoteMid);
    ins.exec();
  }

  recipients = std::move(tos);

  Json::Value message;
  message["mid"] = std::to_string(mid);
  message["kind"] = kind;
  message["target"] = targetCanon;
  message["from"] = uid;
  message["name"] = senderName;
  message["avatar"] = senderAvatar;
  message["text"] = text;
  message["ts"] = static_cast<Json::Int64>(ts);
  if (hasQuote) message["quote"] = buildQuote(db, quoteMid);
  if (quoted) quoted->commit();

  Json::Value out;
  out["message"] = message;
  return out;
}

Json::Value opSearch(sqlite3* db, const std::string& uid, const Json::Value& req) {
  const auto me=parseId(uid);
  auto field=[&](const char* key){return trim(req.get(key,"").asString());};
  const auto kind=field("kind"), target=field("target"), query=field("query");
  const auto date=field("date"), sender=field("sender"), category=field("category");
  if(kind.empty()!=target.empty() || (!kind.empty() && kind!="dm" && kind!="group"))
    throw std::invalid_argument("无效的搜索范围");
  if(query.size()>400 || sender.size()>200 || date.size()>10)
    throw std::invalid_argument("筛选条件过长");
  const auto id=target.empty()?0:parseId(target);
  if(kind=="group" && !requirePrivateAiOwner(db,id,me) && !isMember(db,id,me))
    throw std::invalid_argument("非群成员，无法查看");
  const auto before=field("before");
  // Derive the peer from the authenticated user, never from a caller-supplied uid.
  std::string sql=R"SQL(
    WITH accessible AS (
      SELECT m.mid,m.kind,m.sender,m.target,m.text,m.ts,
             CASE WHEN m.kind='dm' AND m.sender=?1 THEN m.target
                  WHEN m.kind='dm' THEN m.sender ELSE m.target END AS peer,
             coalesce(u.name,b.display_name,m.name) AS author,
             f.image, f.name AS filename
      FROM messages m
      LEFT JOIN users u ON u.uid=m.sender
      LEFT JOIN named_bots b ON m.kind='group' AND b.bid=-m.sender AND b.gid=m.target
      LEFT JOIN files f ON f.mid=m.mid AND f.state=1
      WHERE m.sender<>0 AND m.recalled=0 AND (?2=0 OR m.mid<?2)
        AND ((m.kind='dm' AND (m.sender=?1 OR m.target=?1))
          OR (m.kind='group' AND EXISTS(
              SELECT 1 FROM group_members gm JOIN groups g ON g.gid=gm.gid
              WHERE gm.gid=m.target AND gm.uid=?1 AND (g.private_ai=0 OR g.owner=?1))))
    )
    SELECT mid,kind,sender,target,ts,author,peer,
      CASE WHEN kind='group' THEN (SELECT name FROM groups WHERE gid=peer)
           ELSE (SELECT name FROM users WHERE uid=peer) END,
      CASE WHEN instr(lower(text),lower(?3))>60 THEN '…'||substr(text,instr(lower(text),lower(?3))-35,180)
           ELSE substr(text,1,180) END
    FROM accessible a
    WHERE (?3='' OR instr(lower(text),lower(?3)) OR instr(lower(filename),lower(?3)))
      AND (?4='' OR instr(lower(author),lower(?4)))
      AND (?5='' OR date(ts/1000,'unixepoch','localtime')=?5)
      AND (?6='' OR (kind=?6 AND peer=?7))
      AND NOT EXISTS(SELECT 1 FROM hidden_sessions h
        WHERE h.uid=?1 AND h.kind=a.kind AND h.target=a.peer AND h.last_mid>=a.mid
        AND NOT EXISTS(SELECT 1 FROM messages n WHERE n.mid>h.last_mid AND n.kind=h.kind
          AND ((n.kind='group' AND n.target=h.target) OR (n.kind='dm' AND
            ((n.sender=?1 AND n.target=h.target) OR (n.sender=h.target AND n.target=?1))))))
  )SQL";
  if(category=="file")sql+=" AND image=0";
  else if(category=="image")sql+=" AND image=1";
  else if(category=="text")sql+=" AND image IS NULL";
  else if(category=="link")sql+=" AND (instr(lower(text),'https://') OR instr(lower(text),'http://'))";
  else if(!category.empty())throw std::invalid_argument("无效的消息类型");
  sql+=" ORDER BY mid DESC LIMIT 31";
  Stmt st(db,sql.c_str());
  st.bindInt64(1,me);st.bindInt64(2,before.empty()?0:parseId(before));
  st.bindText(3,query);st.bindText(4,sender);st.bindText(5,date);
  st.bindText(6,kind);st.bindInt64(7,id);
  Json::Value out;
  auto& rows=out["messages"]=Json::Value(Json::arrayValue);
  out["more"]=false;
  while(st.step()){
    if(rows.size()==30){out["more"]=true;break;}
    Json::Value m;
    m["mid"]=std::to_string(st.colInt64(0));m["kind"]=st.colText(1);
    m["from"]=std::to_string(st.colInt64(2));m["target"]=std::to_string(st.colInt64(3));
    m["ts"]=static_cast<Json::Int64>(st.colInt64(4));m["name"]=st.colText(5);
    m["sessionTarget"]=std::to_string(st.colInt64(6));m["title"]=st.colText(7);
    m["text"]=st.colText(8);
    rows.append(std::move(m));
  }
  return out;
}

Json::Value opRecall(sqlite3* db,const std::string& uid,const Json::Value& req,
                     std::vector<std::string>& recipients) {
  const auto me=parseId(uid), mid=parseId(req.get("mid","").asString());
  Tx tx(db);
  Stmt q(db,"SELECT kind,target,sender,name,ts FROM messages WHERE mid=? AND recalled=0 AND sender<>0");
  q.bindInt64(1,mid);
  if(!q.step()) throw std::invalid_argument("消息不存在或已撤回");
  const auto target=q.colInt64(1), sender=q.colInt64(2);
  const bool group=q.colText(0)=="group", own=me==sender;
  if(group){
    bool priv=requirePrivateAiOwner(db,target,me);
    Stmt owner(db,"SELECT owner FROM groups WHERE gid=?");
    owner.bindInt64(1,target);
    if(!owner.step() || !isMember(db,target,me) || (!own && (priv || owner.colInt64(0)!=me)))
      throw std::invalid_argument("无权撤回该消息");
    Stmt members(db,"SELECT uid FROM group_members WHERE gid=?");
    members.bindInt64(1,target);
    while(members.step()) recipients.push_back(std::to_string(members.colInt64(0)));
  }else{
    if(!own) throw std::invalid_argument("只能撤回自己的消息");
    recipients={uid,std::to_string(target)};
  }
  if(own && nowMs()-q.colInt64(4)>120000)
    throw std::invalid_argument("超过两分钟，无法撤回");
  const std::string notice=own?q.colText(3)+" 撤回了一条消息":"群主撤回了 "+q.colText(3)+" 的一条消息";
  Stmt update(db,"UPDATE messages SET recalled=1,text=? WHERE mid=?");
  update.bindText(1,notice);update.bindInt64(2,mid);update.exec();
  for(const char* sql:{"DELETE FROM message_quotes WHERE mid=?1 OR quote_mid=?1",
                       "DELETE FROM file_parts WHERE fid IN (SELECT fid FROM files WHERE mid=?1)",
                       "DELETE FROM files WHERE mid=?1"}){
    Stmt del(db,sql);del.bindInt64(1,mid);del.exec();
  }
  if(group){
    Stmt snapshots(db,"UPDATE bot_requests SET summary='',summarized_until_mid=clear_after_mid "
                      "WHERE summarized_until_mid>=?1 AND clear_after_mid<?1 AND mid IN "
                      "(SELECT mid FROM messages WHERE kind='group' AND target=?2)");
    snapshots.bindInt64(1,mid);snapshots.bindInt64(2,target);snapshots.exec();
    Stmt clear(db,"UPDATE bot_memory SET summary='',summarized_until_mid=clear_after_mid "
                  "WHERE gid=? AND summarized_until_mid>=? AND clear_after_mid<?");
    clear.bindInt64(1,target);clear.bindInt64(2,mid);clear.bindInt64(3,mid);clear.exec();
  }
  tx.commit();
  Json::Value out;
  out["mid"]=std::to_string(mid);out["text"]=notice;
  out["sender"]=std::to_string(sender);
  out["actor"]=uid;
  if(group)out["gid"]=std::to_string(target);
  return out;
}

Json::Value opHistory(sqlite3* db, const std::string& uid, const Json::Value& req) {
  const std::string kind = req.get("kind", "").asString();
  const std::string targetStr = req.get("target", "").asString();

  if (kind != "dm" && kind != "group")
    throw std::invalid_argument("kind 必须为 dm 或 group");

  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 target = parseId(targetStr);

  bool hasBefore = req.isMember("before");
  sqlite3_int64 before = 0;
  if (hasBefore) {
    const std::string b = req.get("before", "").asString();
    if (!isDigits(b)) throw std::invalid_argument("before 格式错误");
    before = parseId(b);
  }

  std::string sql =
      "SELECT mid, kind, target, sender, name, avatar, text, ts, recalled FROM messages WHERE ";
  if (kind == "dm") {
    sql += "kind = 'dm' AND ((sender = ? AND target = ?) OR (sender = ? AND target = ?))";
  } else {
    const bool privateAi = requirePrivateAiOwner(db, target, me);
    if (!privateAi && !isMember(db, target, me))
      throw std::invalid_argument("非群成员，无法查看");
    sql += "kind = 'group' AND target = ?";
  }
  if(req.isMember("around")){
    const auto center=parseId(req["around"].asString());
    Json::Value rows(Json::arrayValue);
    for(bool newer:{false,true}){
      const auto query=sql+(newer?" AND mid>? ORDER BY mid LIMIT 24":" AND mid<=? ORDER BY mid DESC LIMIT 25");
      Stmt s(db,historyQuery(query,newer).c_str());
      int i=1;
      if(kind=="dm"){s.bindInt64(i++,me);s.bindInt64(i++,target);s.bindInt64(i++,target);s.bindInt64(i++,me);}
      else s.bindInt64(i++,target);
      s.bindInt64(i,center);
      std::vector<Json::Value> part;
      while(s.step())part.push_back(rowToMessage(s));
      if(!newer){
        if(part.empty() || part.front()["mid"]!=std::to_string(center))
          throw std::invalid_argument("未找到该消息");
        std::reverse(part.begin(),part.end());
      }
      for(auto& m:part)rows.append(std::move(m));
    }
    Json::Value result;result["messages"]=std::move(rows);return result;
  }
  if (hasBefore) sql += " AND mid < ?";
  sql += " ORDER BY mid DESC LIMIT ?";

  Stmt st(db, historyQuery(sql,false).c_str());
  int idx = 1;
  if (kind == "dm") {
    st.bindInt64(idx++, me);
    st.bindInt64(idx++, target);
    st.bindInt64(idx++, target);
    st.bindInt64(idx++, me);
  } else {
    st.bindInt64(idx++, target);
  }
  if (hasBefore) st.bindInt64(idx++, before);
  st.bindInt64(idx++, kHistoryDefault);

  std::vector<Json::Value> msgs;
  while (st.step()) msgs.push_back(rowToMessage( st));
  std::reverse(msgs.begin(), msgs.end());  // 最近 50 条，正序返回

  Json::Value arr(Json::arrayValue);
  for (auto& m : msgs) arr.append(std::move(m));

  Json::Value out;
  out["messages"] = arr;
  return out;
}

}  // namespace

void initChat(sqlite3* db) {
  const char* sqls[] = {
      "CREATE TABLE IF NOT EXISTS group_alerts(uid INTEGER,gid INTEGER,name TEXT,action TEXT,stamp TEXT,PRIMARY KEY(uid,gid));",
      "CREATE TABLE IF NOT EXISTS groups ("
      "gid INTEGER PRIMARY KEY AUTOINCREMENT,"
      "name TEXT NOT NULL,"
      "owner INTEGER NOT NULL,"
      "private_ai INTEGER NOT NULL DEFAULT 0,"
      "avatar TEXT NOT NULL DEFAULT 'default'"
      ");",
      "CREATE TABLE IF NOT EXISTS group_members ("
      "gid INTEGER NOT NULL,"
      "uid INTEGER NOT NULL,"
      "PRIMARY KEY (gid, uid)"
      ");",
      "CREATE INDEX IF NOT EXISTS idx_members_uid ON group_members(uid);",
      "CREATE TABLE IF NOT EXISTS messages ("
      "mid INTEGER PRIMARY KEY AUTOINCREMENT,"
      "kind TEXT NOT NULL,"
      "target INTEGER NOT NULL,"
      "sender INTEGER NOT NULL,"
      "name TEXT NOT NULL,"
      "avatar TEXT NOT NULL,"
      "text TEXT NOT NULL,"
      "ts INTEGER NOT NULL"
      ");",
      "CREATE TABLE IF NOT EXISTS hidden_sessions(uid INTEGER, kind TEXT, target INTEGER,"
      "last_mid INTEGER NOT NULL, PRIMARY KEY(uid,kind,target));",
      "CREATE TABLE IF NOT EXISTS read_state(uid INTEGER, kind TEXT, target INTEGER,"
      "last_mid INTEGER NOT NULL, PRIMARY KEY(uid,kind,target));",
      "CREATE TABLE IF NOT EXISTS message_quotes("
      "mid INTEGER NOT NULL,"
      "quote_mid INTEGER NOT NULL,"
      "PRIMARY KEY (mid), FOREIGN KEY(mid) REFERENCES messages(mid) ON DELETE CASCADE"
      ");",
      // A single migration watermark keeps pre-upgrade history read.
      "INSERT OR IGNORE INTO read_state SELECT 0,'migration',0,COALESCE(MAX(mid),0) FROM messages;",
      "CREATE INDEX IF NOT EXISTS idx_msg_target ON messages(kind, target, mid);",
      "CREATE INDEX IF NOT EXISTS idx_msg_sender ON messages(kind, sender, target, mid);",
      "CREATE INDEX IF NOT EXISTS idx_msg_target_sender "
      "ON messages(kind, target, sender, mid);",
      "INSERT OR IGNORE INTO sqlite_sequence(name, seq) SELECT 'groups',200000 WHERE NOT EXISTS(SELECT 1 FROM sqlite_sequence WHERE name='groups');",
      nullptr};

  for (int i = 0; sqls[i]; ++i) {
    char* err = nullptr;
    if (sqlite3_exec(db, sqls[i], nullptr, nullptr, &err) != SQLITE_OK) {
      std::string m = err ? err : "初始化聊天模块失败";
      sqlite3_free(err);
      throw std::runtime_error(m);
    }
  }

  {
    Stmt col(db,"SELECT 1 FROM pragma_table_info('messages') WHERE name='recalled'");
    if (!col.step()) Stmt(db,"ALTER TABLE messages ADD COLUMN recalled INTEGER NOT NULL DEFAULT 0").exec();
  }
  // 旧库迁移：groups 表若尚无 private_ai / avatar 列则补齐，兼容既有数据。
  bool hasPrivateAi = false;
  bool hasAvatar = false;
  {
    Stmt st(db, "PRAGMA table_info(groups)");
    while (st.step()) {
      const std::string col = st.colText(1);
      if (col == "private_ai") hasPrivateAi = true;
      else if (col == "avatar") hasAvatar = true;
    }
  }
  if (!hasPrivateAi) {
    char* err = nullptr;
    if (sqlite3_exec(db,
                     "ALTER TABLE groups ADD COLUMN private_ai INTEGER NOT NULL DEFAULT 0",
                     nullptr, nullptr, &err) != SQLITE_OK) {
      std::string m = err ? err : "初始化聊天模块失败";
      sqlite3_free(err);
      throw std::runtime_error(m);
    }
  }
  if (!hasAvatar) {
    char* err = nullptr;
    if (sqlite3_exec(db,
                     "ALTER TABLE groups ADD COLUMN avatar TEXT NOT NULL DEFAULT 'default'",
                     nullptr, nullptr, &err) != SQLITE_OK) {
      std::string m = err ? err : "初始化聊天模块失败";
      sqlite3_free(err);
      throw std::runtime_error(m);
    }
  }
}

Json::Value addGroupSystemNotice(sqlite3* db, sqlite3_int64 gid,
                                 const std::string& text,
                                 std::vector<std::string>& recipients) {
  recipients.clear();
  {
    Stmt st(db, "SELECT uid FROM group_members WHERE gid = ? ORDER BY uid");
    st.bindInt64(1, gid);
    while (st.step()) recipients.push_back(std::to_string(st.colInt64(0)));
  }

  const std::int64_t ts = nowMs();
  sqlite3_int64 mid = 0;
  {
    Stmt ins(db,
             "INSERT INTO messages(kind, target, sender, name, avatar, text, ts) "
             "VALUES('group', ?, 0, 'system', 'default', ?, ?)");
    ins.bindInt64(1, gid);
    ins.bindText(2, text);
    ins.bindInt64(3, ts);
    ins.exec();
    mid = sqlite3_last_insert_rowid(db);
  }

  Json::Value message;
  message["mid"] = std::to_string(mid);
  message["kind"] = "group";
  message["target"] = std::to_string(gid);
  message["from"] = "0";
  message["name"] = "system";
  message["avatar"] = "default";
  message["text"] = text;
  message["ts"] = static_cast<Json::Int64>(ts);
  return message;
}

Json::Value chat(sqlite3* db, const std::string& uid,
                 const Json::Value& req, std::vector<std::string>& recipients) {
  recipients.clear();
  const std::string op = req.get("op", "").asString();
  if (op == "create") return opCreate(db, uid, req);
  if (op == "renameGroup") return opRenameGroup(db, uid, req, recipients);
  if (op == "groupAvatar") return opGroupAvatar(db, uid, req, recipients);
  if (op == "join") return opJoin(db, uid, req, recipients);
  if (op == "ackGroupAlert") {
    Stmt ack(db,"DELETE FROM group_alerts WHERE uid=? AND gid=? AND stamp=?");
    ack.bindInt64(1,parseId(uid)); ack.bindInt64(2,parseId(req["gid"].asString()));
    ack.bindText(3,req["stamp"].asString()); ack.exec();
    return Json::Value(Json::objectValue);
  }
  if (op == "kickMember" || op == "leaveGroup") return removeMember(db, uid, req, recipients);
  if (op == "dissolveGroup") return opDissolveGroup(db, uid, req, recipients);
  if (op == "findGroup") {
    const auto group = getGroup(db, parseId(req.get("gid", "").asString()));
    if (group.get("privateAI", false).asBool())
      throw std::invalid_argument("群不存在");
    Json::Value result;
    result["gid"] = group["gid"];
    result["name"] = group["name"];
    return result;
  }
  if (op == "group") return opGroup(db, uid, req);
  if (op == "hideSession" || op == "restoreSession") return opVisibility(db,uid,req);
  if (op == "markRead") return opMarkRead(db, uid, req);
  if (op == "list") return opList(db, uid);
  if (op == "send") return opSend(db, uid, req, recipients);
  if (op == "recall") return opRecall(db,uid,req,recipients);
  if (op == "searchMessages") return opSearch(db,uid,req);
  if (op == "history") return opHistory(db, uid, req);
  throw std::invalid_argument("未知操作");
}

}  // namespace relay
