#include "security.h"
// RelayChat 轻聊 V3 —— configs 分工文件
// 仅实现 server/v2/configs.h 中的 relay::initConfigs / relay::configs / relay::getConfig。
//
// 设计要点：
//   * namespace relay；配置表 configs 存于聊天库（不含 key），key 存于独立密钥库。
//   * 密钥库默认 ~/.relaychat-keys.sqlite3（0600），可用环境变量 RELAY_KEYS 覆盖，
//     由 initConfigs attach 到同一连接，不影响聊天原库备份，绝不下发 key。
//   * ops：configs / saveConfig / deleteConfig；provider 限 deepseek/openai/gemini/doubao/custom，
//     effort 限 default/none/low/medium/high/max；key 非空、无空白、无控制字符。
//   * 仅限定当前 uid 名下配置；deleteConfig 若被 bots.cid 引用则拒绝。
//   * 业务错误抛 std::invalid_argument(中文)，数据库等异常抛 std::runtime_error。
//   * 本模块运行于 gateway 独占的后台串行线程，不自行开线程。

#include "configs.h"

#include <json/json.h>
#include <sqlite3.h>

#include <sys/stat.h>
#ifdef _WIN32
#include <io.h>
#endif

#include <cstdlib>
#include <stdexcept>
#include <string>
#include <utility>

namespace relay {
namespace {

constexpr int kNameMax = 64;
constexpr int kModelMax = 128;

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
      if (i + 1 >= len || (static_cast<unsigned char>(s[i + 1]) & 0xC0) != 0x80 ||
          c < 0xC2)
        return -1;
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

bool validProvider(const std::string& p) {
  return p == "deepseek" || p == "openai" || p == "gemini" || p == "doubao" || p == "custom";
}

bool validEffort(const std::string& e) {
  return e == "default" || e == "none" || e == "low" || e == "medium" ||
         e == "high" || e == "max";
}

// key 非空且不含空白或控制字符（<= 0x20 或 0x7f）。
void validateKey(const std::string& key) {
  if (key.empty()) throw std::invalid_argument("密钥不能为空");
  for (unsigned char c : key)
    if (c <= 0x20 || c == 0x7f)
      throw std::invalid_argument("密钥不能含空白或控制字符");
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

// 把密钥库路径设为仅属主可读写（0600）；跨平台 best-effort。
void setOwnerOnly(const std::string& path) {
#ifdef _WIN32
  _chmod(path.c_str(), _S_IREAD | _S_IWRITE);
#else
  chmod(path.c_str(), S_IRUSR | S_IWUSR);
#endif
}

// ---------- 各操作 ----------

bool ownsConfig(sqlite3* db, sqlite3_int64 cid, sqlite3_int64 uid) {
  Stmt st(db, "SELECT 1 FROM configs WHERE cid = ? AND uid = ?");
  st.bindInt64(1, cid);
  st.bindInt64(2, uid);
  return st.step();
}

Json::Value listConfigs(sqlite3* db, const std::string& uid, const Json::Value& req) {
  (void)req;
  sqlite3_int64 me = parseId(uid);

  Json::Value arr(Json::arrayValue);
  Stmt st(db,
          "SELECT cid, name, provider, model, effort, base_url FROM configs "
          "WHERE uid = ? ORDER BY cid");
  st.bindInt64(1, me);
  while (st.step()) {
    Json::Value c;
    c["cid"] = std::to_string(st.colInt64(0));
    c["name"] = st.colText(1);
    c["provider"] = st.colText(2);
    c["model"] = st.colText(3);
    c["effort"] = st.colText(4);
    c["baseUrl"] = st.colText(5);
    arr.append(std::move(c));
  }

  Json::Value out;
  out["configs"] = std::move(arr);
  return out;
}

Json::Value saveConfig(sqlite3* db, const std::string& uid, const Json::Value& req) {
  sqlite3_int64 me = parseId(uid);

  const std::string cidStr = req.get("cid", "").asString();
  const bool isUpdate = !cidStr.empty();
  sqlite3_int64 cid = 0;
  if (isUpdate) cid = parseId(cidStr);

  const std::string name = trim(req.get("name", "").asString());
  const int nameLen = utf8Len(name);
  if (nameLen < 1 || nameLen > kNameMax)
    throw std::invalid_argument("名称需为 1-64 字符");

  const std::string provider = trim(req.get("provider", "").asString());
  if (!validProvider(provider))
    throw std::invalid_argument("未知服务商");
  const auto base=trim(req.get("baseUrl","").asString());
  ai::validateBase(provider,base);

  const std::string model = trim(req.get("model", "").asString());
  const int modelLen = utf8Len(model);
  if (modelLen < 1 || modelLen > kModelMax)
    throw std::invalid_argument("model 不能为空");

  std::string effort = trim(req.get("effort", "").asString());
  if (effort.empty()) effort = "default";
  if (!validEffort(effort))
    throw std::invalid_argument("effort 须为 default/none/low/medium/high/max");

  const std::string key = req.get("key", "").asString();
  if (key.size() > 4096 || model.size() > 128 || name.size() > 128)
    throw std::invalid_argument("密钥、名称或模型 ID 过长");
  if (!key.empty()) validateKey(key);
  if (!isUpdate && key.empty()) throw std::invalid_argument("新建配置必须提供密钥");

  if (isUpdate && !ownsConfig(db, cid, me))
    throw std::invalid_argument("配置不存在");

  {
    Tx tx(db);
    if (isUpdate) {
      if (key.empty()) {
        Stmt old(db,"SELECT provider,base_url FROM configs WHERE cid=? AND uid=?");
        old.bindInt64(1,cid);
        old.bindInt64(2,me);
        if (!old.step() || old.colText(0) != provider || old.colText(1) != base)
          throw std::invalid_argument("切换服务商需要填写新密钥");
      }
      Stmt up(db,
              "UPDATE configs SET name=?, provider=?, model=?, effort=?, base_url=? "
              "WHERE cid=? AND uid=?");
      up.bindText(1, name);
      up.bindText(2, provider);
      up.bindText(3, model);
      up.bindText(4, effort);
      up.bindText(5, base);
      up.bindInt64(6, cid);
      up.bindInt64(7, me);
      up.exec();
      if (!key.empty()) {
        Stmt uk(db,
                "INSERT INTO keys.config_keys(cid, key) VALUES(?, ?) "
                "ON CONFLICT(cid) DO UPDATE SET key=excluded.key");
        uk.bindInt64(1, cid);
        uk.bindText(2, key);
        uk.exec();
      }
    } else {
      Stmt ins(db,
               "INSERT INTO configs(uid, name, provider, model, effort, base_url) "
               "VALUES(?, ?, ?, ?, ?, ?)");
      ins.bindInt64(1, me);
      ins.bindText(2, name);
      ins.bindText(3, provider);
      ins.bindText(4, model);
      ins.bindText(5, effort);
      ins.bindText(6, base);
      ins.exec();
      cid = sqlite3_last_insert_rowid(db);

      Stmt ik(db, "INSERT INTO keys.config_keys(cid, key) VALUES(?, ?)");
      ik.bindInt64(1, cid);
      ik.bindText(2, key);
      ik.exec();
    }
    tx.commit();
  }
  return listConfigs(db, uid, req);
}

Json::Value deleteConfig(sqlite3* db, const std::string& uid, const Json::Value& req) {
  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 cid = parseId(req.get("cid", "").asString());

  if (!ownsConfig(db, cid, me)) throw std::invalid_argument("配置不存在");

  {
    Stmt st(db, "SELECT 1 FROM bots WHERE cid = ? LIMIT 1");
    st.bindInt64(1, cid);
    if (st.step()) throw std::invalid_argument("该配置已被机器人引用，无法删除");
  }

  {
    Tx tx(db);
    Stmt del(db, "DELETE FROM configs WHERE cid = ? AND uid = ?");
    del.bindInt64(1, cid);
    del.bindInt64(2, me);
    del.exec();

    Stmt dk(db, "DELETE FROM keys.config_keys WHERE cid = ?");
    dk.bindInt64(1, cid);
    dk.exec();
    tx.commit();
  }
  return listConfigs(db, uid, req);
}

}  // namespace

void initConfigs(sqlite3* db) {
  const char* sqls[] = {
      "CREATE TABLE IF NOT EXISTS configs ("
      "cid INTEGER PRIMARY KEY AUTOINCREMENT,"
      "uid INTEGER NOT NULL,"
      "name TEXT NOT NULL,"
      "provider TEXT NOT NULL,"
      "model TEXT NOT NULL,"
      "effort TEXT NOT NULL"
      ");",
      "CREATE INDEX IF NOT EXISTS idx_configs_uid ON configs(uid);",
      nullptr};

  for (int i = 0; sqls[i]; ++i) {
    char* err = nullptr;
    if (sqlite3_exec(db, sqls[i], nullptr, nullptr, &err) != SQLITE_OK) {
      std::string m = err ? err : "初始化配置模块失败";
      sqlite3_free(err);
      throw std::runtime_error(m);
    }
  }

  if (sqlite3_table_column_metadata(db,"main","configs","base_url",nullptr,nullptr,nullptr,nullptr,nullptr)!=SQLITE_OK) {
    Stmt migrate(db,"ALTER TABLE configs ADD COLUMN base_url TEXT NOT NULL DEFAULT ''");
    migrate.exec();
  }

  // 密钥库路径：RELAY_KEYS 优先，其次 ~/.relaychat-keys.sqlite3，最后当前目录。
  std::string keyPath;
  const char* env = std::getenv("RELAY_KEYS");
  if (env && *env) {
    keyPath = env;
  } else {
    const char* home = std::getenv("HOME");
    if (!home || !*home) home = std::getenv("USERPROFILE");
    if (home && *home) {
      keyPath = std::string(home) + "/.relaychat-keys.sqlite3";
    } else {
      keyPath = ".relaychat-keys.sqlite3";
    }
  }

  // 幂等 attach：先卸载旧的 keys 附加，再按路径附加（同连接重复 init 不冲突）。
  sqlite3_exec(db, "DETACH DATABASE keys", nullptr, nullptr, nullptr);
  {
    sqlite3_stmt* st = nullptr;
    if (sqlite3_prepare_v2(db, security::testing ? "ATTACH DATABASE ?1 AS keys" : "ATTACH DATABASE ?1 AS keys KEY ?2", -1, &st, nullptr) !=
        SQLITE_OK) {
      throw std::runtime_error("数据库错误");
    }
    sqlite3_bind_text(st, 1, keyPath.data(), static_cast<int>(keyPath.size()),
                      SQLITE_TRANSIENT);
    if (!security::testing) {
      auto key = security::secret("api.key");
      sqlite3_bind_text(st, 2, key.data(), static_cast<int>(key.size()), SQLITE_TRANSIENT);
    }
    const int rc = sqlite3_step(st);
    sqlite3_finalize(st);
    if (rc != SQLITE_DONE) throw std::runtime_error("数据库错误");
  }

  // 密钥库仅属主可读写（0600），无论新建或已存在。
  setOwnerOnly(keyPath);

  char* err = nullptr;
  if (sqlite3_exec(db,
                   "CREATE TABLE IF NOT EXISTS keys.config_keys ("
                   "cid INTEGER PRIMARY KEY,"
                   "key TEXT NOT NULL"
                   ");",
                   nullptr, nullptr, &err) != SQLITE_OK) {
    std::string m = err ? err : "初始化配置模块失败";
    sqlite3_free(err);
    throw std::runtime_error(m);
  }
}

Json::Value configs(sqlite3* db, const std::string& uid, const Json::Value& req) {
  const std::string op = req.get("op", "").asString();
  if (op == "configs") return listConfigs(db, uid, req);
  if (op == "saveConfig") return saveConfig(db, uid, req);
  if (op == "deleteConfig") return deleteConfig(db, uid, req);
  throw std::invalid_argument("未知操作");
}

ai::Config getConfig(sqlite3* db, const std::string& uid, const std::string& cid) {
  sqlite3_int64 me = parseId(uid);
  sqlite3_int64 c = parseId(cid);

  ai::Config cfg;
  {
    Stmt st(db, "SELECT provider, model, effort, base_url FROM configs WHERE cid = ? AND uid = ?");
    st.bindInt64(1, c);
    st.bindInt64(2, me);
    if (!st.step()) throw std::invalid_argument("配置不存在");
    cfg.provider = st.colText(0);
    cfg.model = st.colText(1);
    cfg.effort = st.colText(2);
    cfg.baseUrl = st.colText(3);
  }
  {
    Stmt st(db, "SELECT key FROM keys.config_keys WHERE cid = ?");
    st.bindInt64(1, c);
    if (st.step()) cfg.key = st.colText(0);
  }
  return cfg;
}

}  // namespace relay
