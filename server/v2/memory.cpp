// RelayChat 轻聊 V5 —— memory 分工文件
// 仅实现 server/v2/memory.h 中的 relay::initMemory / estimateTokens / assembleContext /
// memoryView / memory / validateCompact / prepareCompaction / uncompressedStats /
// saveSummary / groupMemberUids。
//
// 设计要点：
//   * namespace relay；运行于 gateway 独占的后台串行线程，本模块不自行开线程。
//   * 表 bot_memory(gid,bid,summary,summarized_until_mid,clear_after_mid,updated_at)
//     由 initMemory 幂等创建（gateway 在 initBots 之后调用）。
//   * 上下文装配与压缩统计均以 cutoff = max(summarized_until_mid, clear_after_mid)
//     之后的 messages 为“未压缩窗口”。
//   * 业务错误抛 std::invalid_argument(中文)，数据库等异常抛 std::runtime_error。

#include "memory.h"

#include <json/json.h>
#include <sqlite3.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace relay {
namespace {

constexpr int kContextMaxMessages = 16;
constexpr double kContextMaxTokens = 4000.0;
constexpr double kMessageOverhead = 4.0;
constexpr int kSummaryMaxChars = 1200;
constexpr int kCompactManualMinMessages = 4;

constexpr const char* kSummaryHeader = "\n\n【历史对话记忆摘要】\n";
constexpr const char* kGroupHint = "\n群聊消息以 [昵称]: 前缀标注发言人，请据此区分不同用户。";
constexpr const char* kSummarySystemPrompt =
    "你是对话记忆压缩助手。请把下面的聊天记录压缩成一份简洁的中文摘要，"
    "保留关键人物、重要事实、达成的决定和未完成事项，不超过 1200 字。"
    "直接输出摘要内容，不要输出任何解释或标题。";
constexpr const char* kPrevSummaryHeader = "【之前的记忆摘要】\n";
constexpr const char* kNewChatHeader = "【新增对话】\n";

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

// ---------- 群/成员只读查询（表由 chat/bots 模块建） ----------

sqlite3_int64 groupOwner(sqlite3* db, sqlite3_int64 gid) {
  Stmt st(db, "SELECT owner FROM groups WHERE gid = ?");
  st.bindInt64(1, gid);
  if (!st.step()) throw std::invalid_argument("群不存在");
  return st.colInt64(0);
}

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

bool botExists(sqlite3* db, sqlite3_int64 gid, sqlite3_int64 bid) {
  Stmt st(db, "SELECT 1 FROM bots WHERE gid = ? AND bid = ?");
  st.bindInt64(1, gid);
  st.bindInt64(2, bid);
  return st.step();
}

// ---------- token 估算 ----------

bool isCjk(unsigned int cp) {
  return (cp >= 0x3000 && cp <= 0x303F) ||   // CJK 标点
         (cp >= 0x3400 && cp <= 0x4DBF) ||   // 扩展 A
         (cp >= 0x4E00 && cp <= 0x9FFF) ||   // 基本区
         (cp >= 0xF900 && cp <= 0xFAFF) ||   // 兼容
         (cp >= 0xFF00 && cp <= 0xFFEF) ||   // 全角
         (cp >= 0x20000 && cp <= 0x2A6DF);   // 扩展 B
}

}  // namespace

double estimateTokens(const std::string& text) {
  double tokens = 0.0;
  std::size_t i = 0;
  const std::size_t n = text.size();
  while (i < n) {
    const unsigned char c = static_cast<unsigned char>(text[i]);
    if (c < 0x80) {
      tokens += 0.25;
      i += 1;
      continue;
    }
    unsigned int cp = 0;
    int len = 0;
    if ((c & 0xE0) == 0xC0) { cp = c & 0x1F; len = 2; }
    else if ((c & 0xF0) == 0xE0) { cp = c & 0x0F; len = 3; }
    else if ((c & 0xF8) == 0xF0) { cp = c & 0x07; len = 4; }
    else { tokens += 0.25; i += 1; continue; }  // 非法起始字节，按单字节计
    bool ok = (i + len <= n);
    for (int k = 1; ok && k < len; ++k) {
      const unsigned char cc = static_cast<unsigned char>(text[i + k]);
      if ((cc & 0xC0) != 0x80) { ok = false; break; }
      cp = (cp << 6) | (cc & 0x3F);
    }
    if (!ok) { tokens += 0.25; i += 1; continue; }  // 序列不完整，按单字节计
    i += len;
    if (isCjk(cp)) tokens += 1.5;
    else tokens += 0.25 * len;
  }
  return tokens;
}

void initMemory(sqlite3* db) {
  const char* sql =
      "CREATE TABLE IF NOT EXISTS bot_memory("
      "gid INTEGER NOT NULL,"
      "bid INTEGER NOT NULL,"
      "summary TEXT NOT NULL DEFAULT '',"
      "summarized_until_mid INTEGER NOT NULL DEFAULT 0,"
      "clear_after_mid INTEGER NOT NULL DEFAULT 0,"
      "updated_at INTEGER NOT NULL DEFAULT 0,"
      "PRIMARY KEY(gid, bid)"
      ");";
  char* err = nullptr;
  if (sqlite3_exec(db, sql, nullptr, nullptr, &err) != SQLITE_OK) {
    std::string m = err ? err : "初始化记忆模块失败";
    sqlite3_free(err);
    throw std::runtime_error(m);
  }
}

std::vector<ai::Message> assembleContext(sqlite3* db, sqlite3_int64 gid,
                                         sqlite3_int64 bid,
                                         const std::string& prompt,
                                         sqlite3_int64 questionMid,
                                         const std::string& askerName,
                                         const std::string& question) {
  const bool priv = isPrivateGroup(db, gid);

  std::string summary;
  sqlite3_int64 summarizedUntil = 0, clearAfter = 0;
  {
    Stmt st(db, "SELECT summary, summarized_until_mid, clear_after_mid "
                "FROM bot_requests WHERE mid=? AND bid=?");
    st.bindInt64(1, questionMid);
    st.bindInt64(2, bid);
    if (st.step()) {
      summary = st.colText(0);
      summarizedUntil = st.colInt64(1);
      clearAfter = st.colInt64(2);
    }
  }
  const sqlite3_int64 cutoff = std::max(summarizedUntil, clearAfter);

  std::string system = prompt;
  if (!summary.empty()) {
    system += kSummaryHeader;
    system += summary;
  }
  if (!priv) system += kGroupHint;

  // 历史滑动窗口：最新优先，取满 16 条或 ~4000 tokens，再转正序。
  struct Row {
    sqlite3_int64 sender;
    std::string name;
    std::string text;
  };
  std::vector<Row> rows;
  double tokens = 0.0;
  {
    Stmt st(db,
            "SELECT sender, name, text FROM messages "
            "WHERE kind='group' AND target=? AND sender<>0 AND recalled=0 AND mid>? AND mid<? ORDER BY mid DESC");
    st.bindInt64(1, gid);
    st.bindInt64(2, cutoff);
    st.bindInt64(3, questionMid);
    while (st.step() && static_cast<int>(rows.size()) < kContextMaxMessages) {
      Row r;
      r.sender = st.colInt64(0);
      r.name = st.colText(1);
      r.text = st.colText(2);
      tokens += estimateTokens(r.text) + kMessageOverhead;
      rows.push_back(std::move(r));
      if (tokens >= kContextMaxTokens) break;
    }
  }

  std::vector<ai::Message> out;
  out.push_back(ai::Message{"system", std::move(system)});
  for (auto it = rows.rbegin(); it != rows.rend(); ++it) {
    if (it->sender == -bid) {
      out.push_back(ai::Message{"assistant", it->text});
    } else {
      out.push_back(ai::Message{"user",
                                priv ? it->text : ("[" + it->name + "]: " + it->text)});
    }
  }
  out.push_back(ai::Message{"user", priv ? question
                                         : ("[" + askerName + "]: " + question)});
  return out;
}

Stats uncompressedStats(sqlite3* db, sqlite3_int64 gid, sqlite3_int64 bid) {
  sqlite3_int64 summarizedUntil = 0, clearAfter = 0;
  {
    Stmt st(db, "SELECT summarized_until_mid, clear_after_mid "
                "FROM bot_memory WHERE gid = ? AND bid = ?");
    st.bindInt64(1, gid);
    st.bindInt64(2, bid);
    if (st.step()) {
      summarizedUntil = st.colInt64(0);
      clearAfter = st.colInt64(1);
    }
  }
  const sqlite3_int64 cutoff = std::max(summarizedUntil, clearAfter);

  Stats s;
  Stmt st(db, "SELECT text FROM messages WHERE kind='group' AND target=? AND sender<>0 AND recalled=0 AND mid>?");
  st.bindInt64(1, gid);
  st.bindInt64(2, cutoff);
  while (st.step()) {
    s.count += 1;
    s.tokens += estimateTokens(st.colText(0)) + kMessageOverhead;
  }
  return s;
}

Json::Value memoryView(sqlite3* db, sqlite3_int64 gid, sqlite3_int64 bid,
                       bool compacting) {
  std::string summary;
  sqlite3_int64 summarizedUntil = 0, clearAfter = 0, updatedAt = 0;
  {
    Stmt st(db, "SELECT summary, summarized_until_mid, clear_after_mid, updated_at "
                "FROM bot_memory WHERE gid = ? AND bid = ?");
    st.bindInt64(1, gid);
    st.bindInt64(2, bid);
    if (st.step()) {
      summary = st.colText(0);
      summarizedUntil = st.colInt64(1);
      clearAfter = st.colInt64(2);
      updatedAt = st.colInt64(3);
    }
  }
  const Stats s = uncompressedStats(db, gid, bid);

  Json::Value m;
  m["gid"] = std::to_string(gid);
  m["bid"] = std::to_string(bid);
  m["summary"] = summary;
  m["hasSummary"] = !summary.empty();
  m["summarizedUntilMid"] = std::to_string(summarizedUntil);
  m["clearAfterMid"] = std::to_string(clearAfter);
  m["activeMessages"] = static_cast<Json::Int64>(s.count);
  m["estimatedTokens"] = static_cast<Json::Int64>(std::llround(s.tokens));
  m["compacting"] = compacting;
  m["updatedAt"] = static_cast<Json::Int64>(updatedAt);
  return m;
}

Json::Value memory(sqlite3* db, const std::string& uid, const Json::Value& req,
                   bool compacting) {
  const std::string op = req.get("op", "").asString();
  const sqlite3_int64 me = parseId(uid);
  const sqlite3_int64 gid = parseId(req.get("gid", "").asString());
  const sqlite3_int64 bid = parseId(req.get("bid", "").asString());

  if (op == "botMemory") {
    if (isPrivateGroup(db, gid)) {
      if (groupOwner(db, gid) != me) throw std::invalid_argument("仅主人可访问");
    } else if (!isMember(db, gid, me)) {
      throw std::invalid_argument("非群成员");
    }
    if (!botExists(db, gid, bid)) throw std::invalid_argument("机器人不存在");
    Json::Value out;
    out["memory"] = memoryView(db, gid, bid, compacting);
    return out;
  }

  if (op == "clearBotMemory") {
    if (groupOwner(db, gid) != me) throw std::invalid_argument("仅群主可管理记忆");
    if (!botExists(db, gid, bid)) throw std::invalid_argument("机器人不存在");
    sqlite3_int64 maxMid = 0;
    {
      Stmt st(db, "SELECT COALESCE(MAX(mid),0) FROM messages WHERE kind='group' AND target=?");
      st.bindInt64(1, gid);
      if (st.step()) maxMid = st.colInt64(0);
    }
    {
      Stmt up(db,
              "INSERT INTO bot_memory(gid,bid,summary,summarized_until_mid,"
              "clear_after_mid,updated_at) VALUES(?1,?2,'',?3,?3,?4) "
              "ON CONFLICT(gid,bid) DO UPDATE SET summary='', "
              "summarized_until_mid=excluded.summarized_until_mid, "
              "clear_after_mid=excluded.clear_after_mid, updated_at=excluded.updated_at");
      up.bindInt64(1, gid);
      up.bindInt64(2, bid);
      up.bindInt64(3, maxMid);
      up.bindInt64(4, nowMs());
      up.exec();
    }
    Json::Value out;
    out["memory"] = memoryView(db, gid, bid, compacting);
    return out;
  }

  throw std::invalid_argument("未知操作");
}

void validateCompact(sqlite3* db, const std::string& uid, sqlite3_int64 gid,
                     sqlite3_int64 bid) {
  if (groupOwner(db, gid) != parseId(uid))
    throw std::invalid_argument("仅群主可管理记忆");
  if (!botExists(db, gid, bid)) throw std::invalid_argument("机器人不存在");
  if (uncompressedStats(db, gid, bid).count < kCompactManualMinMessages)
    throw std::invalid_argument("当前对话轮数较少，暂无需压缩");
}

CompactionJob prepareCompaction(sqlite3* db, sqlite3_int64 gid,
                                sqlite3_int64 bid, int keepCount) {
  CompactionJob job;

  std::string prevSummary;
  sqlite3_int64 summarizedUntil = 0, clearAfter = 0;
  {
    Stmt st(db, "SELECT summary, summarized_until_mid, clear_after_mid "
                "FROM bot_memory WHERE gid = ? AND bid = ?");
    st.bindInt64(1, gid);
    st.bindInt64(2, bid);
    if (st.step()) {
      prevSummary = st.colText(0);
      summarizedUntil = st.colInt64(1);
      clearAfter = st.colInt64(2);
    }
  }
  const sqlite3_int64 cutoff = std::max(summarizedUntil, clearAfter);

  struct Row {
    sqlite3_int64 mid;
    sqlite3_int64 sender;
    std::string name;
    std::string text;
  };
  std::vector<Row> rows;
  {
    Stmt st(db, "SELECT mid, sender, name, text FROM messages "
                "WHERE kind='group' AND target=? AND sender<>0 AND recalled=0 AND mid>? ORDER BY mid ASC");
    st.bindInt64(1, gid);
    st.bindInt64(2, cutoff);
    while (st.step()) {
      Row r;
      r.mid = st.colInt64(0);
      r.sender = st.colInt64(1);
      r.name = st.colText(2);
      r.text = st.colText(3);
      rows.push_back(std::move(r));
    }
  }

  const std::size_t n = rows.size();
  if (n <= static_cast<std::size_t>(keepCount)) return job;  // hasWork = false
  const std::size_t summarizeCount = n - static_cast<std::size_t>(keepCount);
  job.untilMid = rows[summarizeCount - 1].mid;

  std::string lines;
  for (std::size_t i = 0; i < summarizeCount; ++i) {
    if (i) lines += "\n";
    if (rows[i].sender == -bid) lines += "助手：" + rows[i].text;
    else lines += rows[i].name + "：" + rows[i].text;
  }

  std::string userContent;
  if (!prevSummary.empty()) {
    userContent += kPrevSummaryHeader;
    userContent += prevSummary;
    userContent += "\n\n";
    userContent += kNewChatHeader;
  }
  userContent += lines;

  job.messages.push_back(ai::Message{"system", kSummarySystemPrompt});
  job.messages.push_back(ai::Message{"user", std::move(userContent)});

  {
    Stmt st(db, "SELECT owner FROM groups WHERE gid = ?");
    st.bindInt64(1, gid);
    if (st.step()) job.ownerUid = std::to_string(st.colInt64(0));
  }
  {
    Stmt st(db, "SELECT cid FROM bots WHERE gid = ? AND bid = ?");
    st.bindInt64(1, gid);
    st.bindInt64(2, bid);
    if (st.step()) job.cid = st.colText(0);
  }
  job.hasWork = true;
  return job;
}

void saveSummary(sqlite3* db, sqlite3_int64 gid, sqlite3_int64 bid,
                 sqlite3_int64 untilMid, const std::string& summary) {
  const std::string s = utf8Truncate(trim(summary), kSummaryMaxChars);
  if (s.empty()) return;  // 摘要为空则不推进水位，避免丢失上下文
  if (!botExists(db, gid, bid)) return;  // 机器人已删除，丢弃该压缩结果

  // 压缩期间若发生了 clearBotMemory（clear_after_mid 已越过本次压缩水位），
  // 丢弃过期摘要，避免把已被清空的历史重新注入上下文。
  sqlite3_int64 clearAfter = 0;
  {
    Stmt st(db, "SELECT clear_after_mid FROM bot_memory WHERE gid = ? AND bid = ?");
    st.bindInt64(1, gid);
    st.bindInt64(2, bid);
    if (st.step()) clearAfter = st.colInt64(0);
  }
  if (clearAfter > untilMid) return;

  Stmt up(db,
          "INSERT INTO bot_memory(gid,bid,summary,summarized_until_mid,updated_at) "
          "VALUES(?1,?2,?3,?4,?5) "
          "ON CONFLICT(gid,bid) DO UPDATE SET summary=excluded.summary, "
          "summarized_until_mid=excluded.summarized_until_mid, updated_at=excluded.updated_at");
  up.bindInt64(1, gid);
  up.bindInt64(2, bid);
  up.bindText(3, s);
  up.bindInt64(4, untilMid);
  up.bindInt64(5, nowMs());
  up.exec();
}

std::vector<std::string> groupMemberUids(sqlite3* db, sqlite3_int64 gid) {
  std::vector<std::string> uids;
  Stmt st(db, "SELECT uid FROM group_members WHERE gid = ? ORDER BY uid");
  st.bindInt64(1, gid);
  while (st.step()) uids.push_back(std::to_string(st.colInt64(0)));
  return uids;
}

}  // namespace relay
