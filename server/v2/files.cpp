// RelayChat 轻聊 V3 —— files 分工文件
// 仅实现 server/v2/files.h 中的 relay::initFiles / relay::files。
//
// 设计要点（对应 V3.md 的 files 分工）：
//   * namespace relay；会话与成员校验复用 accounts.h 的 getUser，消息落库复用
//     chat.h 的 relay::chat(send)（finishFile 经其完成成员复核并填充 recipients）。
//   * 表：files（上传台账，fid 全局自增）、file_parts（分块，base64 持久化）。
//   * beginFile 校验会话/文件名/大小 1-8MiB；partFile 校验序号连续与每块长度；
//     finishFile 原子完成（先经 chat 落消息，再在事务内标记完成并关联 mid）；
//     readFile 逐请求校验私聊双方或群成员才可下载已完成文件。
//   * 业务错误抛 std::invalid_argument(中文)，数据库等异常抛 std::runtime_error。
//   * 本模块运行于 gateway 独占的后台串行线程，不自行开线程；禁止读写客户端路径。

#include "files.h"

#include "accounts.h"
#include "chat.h"

#include <json/json.h>
#include <sqlite3.h>

#include <chrono>
#include <cstdint>
#include <stdexcept>
#include <string>
#include <vector>

namespace relay {
namespace {

constexpr int kNameMaxLen = 64;                 // 文件名长度上限（UTF-8 码点）
constexpr std::int64_t kChunkRaw = 24576;       // 每块原始字节数
constexpr std::int64_t kMinSize = 1;
constexpr std::int64_t kMaxSize = 8 * 1024 * 1024;  // 8 MiB
constexpr int kMaxInFlight = 8;                 // 每人在途文件数量上限
constexpr std::int64_t kInFlightExpireMs = 60 * 60 * 1000;  // 在途文件过期 1 小时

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
      const unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
      const unsigned char c2 = static_cast<unsigned char>(s[i + 2]);
      if ((c1 & 0xC0) != 0x80 || (c2 & 0xC0) != 0x80) return -1;
      if (c == 0xE0 && c1 < 0xA0) return -1;
      if (c == 0xED && c1 >= 0xA0) return -1;
      i += 3;
    } else if ((c & 0xF8) == 0xF0) {
      if (i + 3 >= len) return -1;
      const unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
      const unsigned char c2 = static_cast<unsigned char>(s[i + 2]);
      const unsigned char c3 = static_cast<unsigned char>(s[i + 3]);
      if ((c1 & 0xC0) != 0x80 || (c2 & 0xC0) != 0x80 || (c3 & 0xC0) != 0x80) return -1;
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

std::string trim(const std::string& s) {
  std::size_t b = 0, e = s.size();
  auto ws = [](unsigned char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f';
  };
  while (b < e && ws(static_cast<unsigned char>(s[b]))) ++b;
  while (e > b && ws(static_cast<unsigned char>(s[e - 1]))) --e;
  return s.substr(b, e - b);
}

// 文件名：去空白后 1-64 字符，禁止控制字符与路径分隔符（服务端不读客户端路径）。
bool validFileName(const std::string& name) {
  const int len = utf8Len(name);
  if (len < 1 || len > kNameMaxLen) return false;
  for (unsigned char c : name) {
    if (c < 0x20 || c == 0x7F) return false;
    if (c == '/' || c == '\\') return false;
  }
  return true;
}

// ---------- 标准 base64 解码（仅用于校验块长度）----------

int b64Value(unsigned char c) {
  if (c >= 'A' && c <= 'Z') return c - 'A';
  if (c >= 'a' && c <= 'z') return c - 'a' + 26;
  if (c >= '0' && c <= '9') return c - '0' + 52;
  if (c == '+') return 62;
  if (c == '/') return 63;
  return -1;
}

std::string base64Decode(const std::string& s) {
  const std::size_t n = s.size();
  if (n == 0) throw std::invalid_argument("分块为空");
  if (n % 4 != 0) throw std::invalid_argument("分块编码无效");
  std::string out;
  out.reserve(n / 4 * 3);
  for (std::size_t i = 0; i < n; i += 4) {
    const bool last = (i + 4 == n);
    const int a = b64Value(static_cast<unsigned char>(s[i]));
    const int b = b64Value(static_cast<unsigned char>(s[i + 1]));
    if (a < 0 || b < 0) throw std::invalid_argument("分块编码无效");
    const char c2 = s[i + 2];
    const char c3 = s[i + 3];
    int c = 0, d = 0;
    bool emit2 = true, emit3 = true;
    if (c2 == '=') {
      if (!last || c3 != '=') throw std::invalid_argument("分块编码无效");
      emit2 = false;
      emit3 = false;
    } else {
      c = b64Value(static_cast<unsigned char>(c2));
      if (c < 0) throw std::invalid_argument("分块编码无效");
    }
    if (c3 == '=') {
      if (!last) throw std::invalid_argument("分块编码无效");
      emit3 = false;
    } else {
      d = b64Value(static_cast<unsigned char>(c3));
      if (d < 0) throw std::invalid_argument("分块编码无效");
    }
    const std::uint32_t v = (std::uint32_t(a) << 18) | (std::uint32_t(b) << 12) |
                            (std::uint32_t(c) << 6) | std::uint32_t(d);
    out.push_back(static_cast<char>((v >> 16) & 0xFF));
    if (emit2) out.push_back(static_cast<char>((v >> 8) & 0xFF));
    if (emit3) out.push_back(static_cast<char>(v & 0xFF));
  }
  return out;
}

// 标准 base64 编码（用于把图片原始字节打包为 data URL）。
std::string base64Encode(const std::string& in) {
  static const char* kTbl =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  const std::size_t n = in.size();
  std::string out;
  out.reserve((n + 2) / 3 * 4);
  std::size_t i = 0;
  while (i + 2 < n) {
    const std::uint32_t v = (static_cast<std::uint32_t>(static_cast<unsigned char>(in[i])) << 16) |
                            (static_cast<std::uint32_t>(static_cast<unsigned char>(in[i + 1])) << 8) |
                            static_cast<std::uint32_t>(static_cast<unsigned char>(in[i + 2]));
    out.push_back(kTbl[(v >> 18) & 0x3F]);
    out.push_back(kTbl[(v >> 12) & 0x3F]);
    out.push_back(kTbl[(v >> 6) & 0x3F]);
    out.push_back(kTbl[v & 0x3F]);
    i += 3;
  }
  if (i + 1 == n) {
    const std::uint32_t v = static_cast<std::uint32_t>(static_cast<unsigned char>(in[i])) << 16;
    out.push_back(kTbl[(v >> 18) & 0x3F]);
    out.push_back(kTbl[(v >> 12) & 0x3F]);
    out.push_back('=');
    out.push_back('=');
  } else if (i + 2 == n) {
    const std::uint32_t v = (static_cast<std::uint32_t>(static_cast<unsigned char>(in[i])) << 16) |
                            (static_cast<std::uint32_t>(static_cast<unsigned char>(in[i + 1])) << 8);
    out.push_back(kTbl[(v >> 18) & 0x3F]);
    out.push_back(kTbl[(v >> 12) & 0x3F]);
    out.push_back(kTbl[(v >> 6) & 0x3F]);
    out.push_back('=');
  }
  return out;
}

// ---------- SQLite 工具 ----------

struct Stmt {
  sqlite3_stmt* p = nullptr;

  explicit Stmt(sqlite3* db, const char* sql) {
    if (sqlite3_prepare_v2(db, sql, -1, &p, nullptr) != SQLITE_OK) {
      if (p) {
        sqlite3_finalize(p);
        p = nullptr;
      }
      throw std::runtime_error("数据库错误");
    }
  }
  ~Stmt() {
    if (p) sqlite3_finalize(p);
  }
  Stmt(const Stmt&) = delete;
  Stmt& operator=(const Stmt&) = delete;

  void bindText(int i, const std::string& v) {
    if (sqlite3_bind_text(p, i, v.data(), static_cast<int>(v.size()),
                          SQLITE_TRANSIENT) != SQLITE_OK)
      throw std::runtime_error("数据库错误");
  }
  void bindInt64(int i, sqlite3_int64 v) {
    if (sqlite3_bind_int64(p, i, v) != SQLITE_OK) throw std::runtime_error("数据库错误");
  }
  bool step() { return sqlite3_step(p) == SQLITE_ROW; }
  void exec() {
    const int rc = sqlite3_step(p);
    if (rc != SQLITE_DONE && rc != SQLITE_ROW) throw std::runtime_error("数据库错误");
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
    if (sqlite3_exec(db, "SAVEPOINT file_tx", nullptr, nullptr, &err) != SQLITE_OK) {
      std::string m = err ? err : "开启事务失败";
      sqlite3_free(err);
      throw std::runtime_error(m);
    }
  }
  ~Tx() {
    if (!done) {
      char* err = nullptr;
      sqlite3_exec(db, "ROLLBACK TO file_tx; RELEASE file_tx", nullptr, nullptr, &err);
      sqlite3_free(err);
    }
  }
  void commit() {
    if (done) return;
    char* err = nullptr;
    if (sqlite3_exec(db, "RELEASE file_tx", nullptr, nullptr, &err) != SQLITE_OK) {
      std::string m = err ? err : "提交事务失败";
      sqlite3_free(err);
      throw std::runtime_error(m);
    }
    done = true;
  }
};

// ---------- 内部查询 ----------

bool isMember(sqlite3* db, sqlite3_int64 gid, sqlite3_int64 uid) {
  Stmt st(db, "SELECT 1 FROM group_members WHERE gid = ? AND uid = ?");
  st.bindInt64(1, gid);
  st.bindInt64(2, uid);
  return st.step();
}

struct FileRow {
  sqlite3_int64 fid;
  std::string kind;
  sqlite3_int64 target;
  sqlite3_int64 uploader;
  std::string name;
  sqlite3_int64 size;
  sqlite3_int64 received;
  int image;
  int state;
  sqlite3_int64 mid;  // 0 表示尚未关联消息
};

FileRow getFile(sqlite3* db, sqlite3_int64 fid) {
  Stmt st(db,
          "SELECT fid, kind, target, uploader, name, size, received, image, state, "
          "COALESCE(mid, 0) FROM files WHERE fid = ?");
  st.bindInt64(1, fid);
  if (!st.step()) throw std::invalid_argument("文件不存在");
  FileRow f;
  f.fid = st.colInt64(0);
  f.kind = st.colText(1);
  f.target = st.colInt64(2);
  f.uploader = st.colInt64(3);
  f.name = st.colText(4);
  f.size = st.colInt64(5);
  f.received = st.colInt64(6);
  f.image = static_cast<int>(st.colInt64(7));
  f.state = static_cast<int>(st.colInt64(8));
  f.mid = st.colInt64(9);
  return f;
}

// 清理过期在途文件（含其分块）。
void cleanupExpired(sqlite3* db) {
  const std::int64_t cutoff = nowMs() - kInFlightExpireMs;
  std::vector<sqlite3_int64> stale;
  {
    Stmt st(db, "SELECT fid FROM files WHERE state = 0 AND created_at < ?");
    st.bindInt64(1, cutoff);
    while (st.step()) stale.push_back(st.colInt64(0));
  }
  for (const sqlite3_int64 fid : stale) {
    {
      Stmt del(db, "DELETE FROM file_parts WHERE fid = ?");
      del.bindInt64(1, fid);
      del.exec();
    }
    Stmt del(db, "DELETE FROM files WHERE fid = ?");
    del.bindInt64(1, fid);
    del.exec();
  }
}

// ---------- 各操作 ----------

Json::Value opBegin(sqlite3* db, const std::string& uid, const Json::Value& req) {
  if (uid.empty()) throw std::invalid_argument("未登录");

  const std::string kind = req.get("kind", "").asString();
  const std::string targetStr = req.get("target", "").asString();
  const std::string name = trim(req.get("name", "").asString());

  if (kind != "dm" && kind != "group")
    throw std::invalid_argument("kind 必须为 dm 或 group");
  if (!req.isMember("size") || !req["size"].isIntegral())
    throw std::invalid_argument("size 无效");
  const std::int64_t size = req["size"].asInt64();
  if (size < kMinSize || size > kMaxSize)
    throw std::invalid_argument("文件大小需为 1-8MiB");
  if (!validFileName(name)) throw std::invalid_argument("文件名无效");
  const bool image = req.get("image", false).asBool();

  const sqlite3_int64 me = parseId(uid);
  const sqlite3_int64 target = parseId(targetStr);
  if (kind == "dm") {
    if (target == me) throw std::invalid_argument("不能向自己发送文件");
    getUser(db, std::to_string(target));  // 对方必须存在
  } else {
    if (!isMember(db, target, me))
      throw std::invalid_argument("非群成员，无法发送文件");
    Stmt ai(db, "SELECT 1 FROM groups WHERE gid=? AND private_ai=1");
    ai.bindInt64(1, target);
    if (ai.step() && !image)
      throw std::invalid_argument("AI 私聊暂不支持发送非图片文件");
  }

  cleanupExpired(db);

  const auto nonce = req.get("clientNonce", "").asString();
  if (nonce.size() > 100) throw std::invalid_argument("无效的发送编号");
  Tx attempt(db);
  if (!nonce.empty()) {
    // A lost finish acknowledgement must not cause another upload or message.
    sqlite3_int64 previous = 0;
    {
      Stmt find(db, "SELECT fid FROM upload_attempts WHERE uid=? AND nonce=?");
      find.bindInt64(1, me);
      find.bindText(2, nonce);
      if (find.step()) previous = find.colInt64(0);
    }
    if (previous) {
      const auto old = getFile(db, previous);
      if (old.state == 1) {
        Json::Value out;
        out["fid"] = std::to_string(previous);
        out["duplicate"] = true;
        attempt.commit();
        return out;
      }
      for (const auto sql : {"DELETE FROM file_parts WHERE fid=?", "DELETE FROM files WHERE fid=?"}) {
        Stmt del(db, sql);
        del.bindInt64(1, previous);
        del.exec();
      }
    }
  }

  {
    Stmt st(db, "SELECT COUNT(*) FROM files WHERE uploader = ? AND state = 0");
    st.bindInt64(1, me);
    st.step();
    if (st.colInt64(0) >= kMaxInFlight)
      throw std::invalid_argument("在途文件过多，请稍后再试");
  }

  sqlite3_int64 fid = 0;
  {
    Stmt ins(db,
             "INSERT INTO files(kind, target, uploader, name, size, received, image, "
             "state, mid, created_at) VALUES(?, ?, ?, ?, ?, 0, ?, 0, NULL, ?)");
    ins.bindText(1, kind);
    ins.bindInt64(2, target);
    ins.bindInt64(3, me);
    ins.bindText(4, name);
    ins.bindInt64(5, size);
    ins.bindInt64(6, image ? 1 : 0);
    ins.bindInt64(7, nowMs());
    ins.exec();
    fid = sqlite3_last_insert_rowid(db);
    if (!nonce.empty()) {
      Stmt save(db, "INSERT INTO upload_attempts VALUES(?,?,?)");
      save.bindInt64(1, me);
      save.bindText(2, nonce);
      save.bindInt64(3, fid);
      save.exec();
    }
  }
  attempt.commit();

  Json::Value out;
  out["fid"] = std::to_string(fid);
  return out;
}

Json::Value opPart(sqlite3* db, const std::string& uid, const Json::Value& req) {
  if (uid.empty()) throw std::invalid_argument("未登录");

  const sqlite3_int64 fid = parseId(req.get("fid", "").asString());
  if (!req.isMember("index") || !req["index"].isIntegral() ||
      req["index"].asInt64() < 0)
    throw std::invalid_argument("index 无效");
  const std::int64_t index = req["index"].asInt64();
  const std::string chunkB64 = req.get("chunk", "").asString();

  const FileRow f = getFile(db, fid);
  const sqlite3_int64 me = parseId(uid);
  if (f.uploader != me) throw std::invalid_argument("只能上传本人文件");
  if (f.state != 0) throw std::invalid_argument("文件已完成，无法续传");

  sqlite3_int64 have = 0;
  {
    Stmt st(db, "SELECT COUNT(*) FROM file_parts WHERE fid = ?");
    st.bindInt64(1, fid);
    st.step();
    have = st.colInt64(0);
  }
  if (index != have) throw std::invalid_argument("分块序号必须连续");

  const std::int64_t totalParts = (f.size + kChunkRaw - 1) / kChunkRaw;
  if (index >= totalParts) throw std::invalid_argument("分块序号越界");

  const std::string raw = base64Decode(chunkB64);
  const std::int64_t rawLen = static_cast<std::int64_t>(raw.size());
  std::int64_t expected = kChunkRaw;
  if (index == totalParts - 1) expected = f.size - index * kChunkRaw;
  if (rawLen != expected) throw std::invalid_argument("分块长度错误");

  {
    Tx tx(db);
    Stmt ins(db, "INSERT INTO file_parts(fid, idx, chunk) VALUES(?, ?, ?)");
    ins.bindInt64(1, fid);
    ins.bindInt64(2, index);
    ins.bindText(3, chunkB64);
    ins.exec();
    Stmt upd(db, "UPDATE files SET received = received + ? WHERE fid = ?");
    upd.bindInt64(1, rawLen);
    upd.bindInt64(2, fid);
    upd.exec();
    tx.commit();
  }

  return Json::Value(Json::objectValue);
}

Json::Value opFinish(sqlite3* db, const std::string& uid, const Json::Value& req,
                     std::vector<std::string>& recipients) {
  if (uid.empty()) throw std::invalid_argument("未登录");

  const sqlite3_int64 fid = parseId(req.get("fid", "").asString());
  const sqlite3_int64 me = parseId(uid);
  const FileRow f = getFile(db, fid);
  if (f.uploader != me) throw std::invalid_argument("只能完成本人上传的文件");
  if (f.state != 0) throw std::invalid_argument("文件已处理");
  if (f.received != f.size) throw std::invalid_argument("文件尚未上传完整");

  const std::string text = f.image ? "[图片]" : ("[文件] " + f.name);

  // 复用 chat 的 send 完成成员复核并落消息（其内部自带事务并填充 recipients）。
  Json::Value sendReq(Json::objectValue);
  sendReq["op"] = "send";
  sendReq["kind"] = f.kind;
  sendReq["target"] = std::to_string(f.target);
  sendReq["text"] = text;
  Json::Value data = chat(db, uid, sendReq, recipients);

  Json::Value message = data["message"];
  const sqlite3_int64 mid = parseId(message.get("mid", "").asString());

  {
    Tx tx(db);
    Stmt upd(db, "UPDATE files SET state = 1, mid = ? WHERE fid = ? AND state = 0");
    upd.bindInt64(1, mid);
    upd.bindInt64(2, fid);
    upd.exec();
    if (sqlite3_changes(db) != 1) throw std::invalid_argument("文件状态已变化");
    tx.commit();
  }

  Json::Value file;
  file["fid"] = std::to_string(f.fid);
  file["name"] = f.name;
  file["size"] = static_cast<Json::Int64>(f.size);
  file["image"] = f.image != 0;
  message["file"] = file;

  Json::Value out;
  out["message"] = message;
  return out;
}

Json::Value opRead(sqlite3* db, const std::string& uid, const Json::Value& req) {
  if (uid.empty()) throw std::invalid_argument("未登录");

  const sqlite3_int64 fid = parseId(req.get("fid", "").asString());
  if (!req.isMember("index") || !req["index"].isIntegral() ||
      req["index"].asInt64() < 0)
    throw std::invalid_argument("index 无效");
  const std::int64_t index = req["index"].asInt64();

  const FileRow f = getFile(db, fid);
  if (f.state != 1) throw std::invalid_argument("文件尚未完成，无法下载");

  const sqlite3_int64 me = parseId(uid);
  if (f.kind == "dm") {
    if (me != f.uploader && me != f.target)
      throw std::invalid_argument("无权下载该文件");
  } else {
    if (!isMember(db, f.target, me))
      throw std::invalid_argument("无权下载该文件");
  }

  Stmt st(db, "SELECT chunk FROM file_parts WHERE fid = ? AND idx = ?");
  st.bindInt64(1, fid);
  st.bindInt64(2, index);
  if (!st.step()) throw std::invalid_argument("分块不存在");

  Json::Value out;
  out["chunk"] = st.colText(0);
  return out;
}

}  // namespace

std::string fileBlockFrame(const std::string& id, const Json::Value& data) {
  if (id.empty() || id.size()>64) throw std::invalid_argument("无效请求编号");
  return std::string(1,static_cast<char>(id.size())) + id + base64Decode(data["chunk"].asString());
}

void initFiles(sqlite3* db) {
  const char* sqls[] = {
      "CREATE TABLE IF NOT EXISTS files ("
      "fid INTEGER PRIMARY KEY AUTOINCREMENT,"
      "kind TEXT NOT NULL,"
      "target INTEGER NOT NULL,"
      "uploader INTEGER NOT NULL,"
      "name TEXT NOT NULL,"
      "size INTEGER NOT NULL,"
      "received INTEGER NOT NULL DEFAULT 0,"
      "image INTEGER NOT NULL DEFAULT 0,"
      "state INTEGER NOT NULL DEFAULT 0,"
      "mid INTEGER,"
      "created_at INTEGER NOT NULL"
      ");",
      "CREATE INDEX IF NOT EXISTS idx_files_uploader_state ON files(uploader, state);",
      "CREATE INDEX IF NOT EXISTS idx_files_mid ON files(mid);",
      "CREATE TABLE IF NOT EXISTS upload_attempts ("
      "uid INTEGER,nonce TEXT,fid INTEGER REFERENCES files(fid) ON DELETE CASCADE,"
      "PRIMARY KEY(uid,nonce));",
      "CREATE TABLE IF NOT EXISTS file_parts ("
      "fid INTEGER NOT NULL,"
      "idx INTEGER NOT NULL,"
      "chunk TEXT NOT NULL,"
      "PRIMARY KEY (fid, idx)"
      ");",
      nullptr};

  for (int i = 0; sqls[i]; ++i) {
    char* err = nullptr;
    if (sqlite3_exec(db, sqls[i], nullptr, nullptr, &err) != SQLITE_OK) {
      std::string m = err ? err : "初始化文件模块失败";
      sqlite3_free(err);
      throw std::runtime_error(m);
    }
  }
  cleanupExpired(db);
}

Json::Value files(sqlite3* db, const std::string& uid,
                  const Json::Value& req, std::vector<std::string>& recipients) {
  recipients.clear();
  const std::string op = req.get("op", "").asString();
  if (op == "beginFile") return opBegin(db, uid, req);
  if (op == "partFile") return opPart(db, uid, req);
  if (op == "finishFile") return opFinish(db, uid, req, recipients);
  if (op == "readFile") return opRead(db, uid, req);
  throw std::invalid_argument("未知操作");
}

std::string readGroupImageDataUrl(sqlite3* db, sqlite3_int64 gid, sqlite3_int64 fid) {
  // 校验：图片存在、归属该群、已完成上传、且标记为图片。
  std::int64_t size = 0;
  {
    Stmt st(db,
            "SELECT size FROM files "
            "WHERE fid = ? AND kind = 'group' AND target = ? AND state = 1 AND image = 1");
    st.bindInt64(1, fid);
    st.bindInt64(2, gid);
    if (!st.step())
      throw std::invalid_argument("图片不存在或无权访问该图片");
    size = st.colInt64(0);
  }

  // 读取全部分块（idx 升序），解码拼接为原始字节，并校验总长。
  std::string raw;
  raw.reserve(static_cast<std::size_t>(size));
  {
    Stmt st(db, "SELECT chunk FROM file_parts WHERE fid = ? ORDER BY idx ASC");
    st.bindInt64(1, fid);
    while (st.step()) raw += base64Decode(st.colText(0));
  }
  if (static_cast<std::int64_t>(raw.size()) != size)
    throw std::invalid_argument("图片不存在或无权访问该图片");

  // 按魔数识别 MIME 类型。
  const auto byteAt = [&raw](std::size_t i) {
    return i < raw.size() ? static_cast<unsigned char>(raw[i]) : 0u;
  };
  std::string mime;
  if (raw.size() >= 3 && byteAt(0) == 0xFF && byteAt(1) == 0xD8 && byteAt(2) == 0xFF) {
    mime = "image/jpeg";
  } else if (raw.size() >= 8 && byteAt(0) == 0x89 && byteAt(1) == 0x50 &&
             byteAt(2) == 0x4E && byteAt(3) == 0x47 && byteAt(4) == 0x0D &&
             byteAt(5) == 0x0A && byteAt(6) == 0x1A && byteAt(7) == 0x0A) {
    mime = "image/png";
  } else if (raw.size() >= 4 && byteAt(0) == 0x47 && byteAt(1) == 0x49 &&
             byteAt(2) == 0x46 && byteAt(3) == 0x38) {
    mime = "image/gif";
  } else if (raw.size() >= 12 && byteAt(0) == 'R' && byteAt(1) == 'I' &&
             byteAt(2) == 'F' && byteAt(3) == 'F' &&
             byteAt(8) == 'W' && byteAt(9) == 'E' && byteAt(10) == 'B' &&
             byteAt(11) == 'P') {
    mime = "image/webp";
  } else {
    throw std::invalid_argument("不支持的图片格式，请使用 JPEG、PNG、WebP 或 GIF");
  }

  return "data:" + mime + ";base64," + base64Encode(raw);
}

}  // namespace relay
