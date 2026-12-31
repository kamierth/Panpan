// RelayChat 轻聊 V2 —— accounts 分工文件
//
// 账号体系：register / login / profile / user。
// 只操作 users 表。业务错误抛 std::invalid_argument(中文)，其他异常
// （SQLite / libsodium）抛 std::runtime_error，由 gateway 统一对外显示通用错误。
//
// libsodium：WSL 已安装 libsodium.so.23 但无开发头，故此处以准确的 extern "C"
// 声明直接调用 crypto_pwhash_str / crypto_pwhash_str_verify 及参数查询函数，
// 严禁自造哈希。

#include "accounts.h"

#include <cstdint>
#include <cstring>
#include <stdexcept>
#include <string>

namespace relay {
namespace {

constexpr int kNameMax = 24;
constexpr std::size_t kPassMin = 8;
constexpr std::size_t kPassMax = 128;
constexpr std::int64_t kInt64Max = 9223372036854775807LL;

// ---- libsodium 精确 extern "C" 声明（与已安装库 ABI 一致）----
extern "C" {
const char* crypto_pwhash_strprefix(void);
unsigned long long crypto_pwhash_opslimit_interactive(void);
std::size_t crypto_pwhash_memlimit_interactive(void);
std::size_t crypto_pwhash_strbytes(void);
int crypto_pwhash_str(char* out, const char* passwd, unsigned long long passwdlen,
                      unsigned long long opslimit, std::size_t memlimit);
int crypto_pwhash_str_verify(const char* str, const char* passwd,
                             unsigned long long passwdlen);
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

// 去除首尾空白（空格、制表、换行、回车、垂直制表、换页）。
std::string trim(const std::string& s) {
    std::size_t b = 0, e = s.size();
    while (b < e) {
        const unsigned char c = static_cast<unsigned char>(s[b]);
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f')
            ++b;
        else
            break;
    }
    while (e > b) {
        const unsigned char c = static_cast<unsigned char>(s[e - 1]);
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f')
            --e;
        else
            break;
    }
    return s.substr(b, e - b);
}

// 头像必须为 user_01 至 user_06 的资源名。
bool validAvatar(const std::string& a) {
    if (a == "default") return true;
    const std::string prefix="data:image/jpeg;base64,";
    if (a.size()<=16000 && a.starts_with(prefix) && a.size()>prefix.size() &&
        a.find_first_not_of("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=",prefix.size())==std::string::npos) return true;
    return a == "user_01" || a == "user_02" || a == "user_03" ||
           a == "user_04" || a == "user_05" || a == "user_06";
}

// 解析十进制账号字符串，非法或越界抛业务错误。
sqlite3_int64 parseUid(const std::string& s) {
    if (s.empty())
        throw std::invalid_argument("账号格式错误");
    sqlite3_int64 v = 0;
    for (char c : s) {
        if (c < '0' || c > '9')
            throw std::invalid_argument("账号格式错误");
        const int d = c - '0';
        if (v > (kInt64Max - d) / 10)
            throw std::invalid_argument("账号格式错误");
        v = v * 10 + d;
    }
    if (v <= 0)
        throw std::invalid_argument("账号格式错误");
    return v;
}

// 执行无结果 SQL。
void execSql(sqlite3* db, const char* sql) {
    char* err = nullptr;
    if (sqlite3_exec(db, sql, nullptr, nullptr, &err) != SQLITE_OK) {
        std::string msg = err ? err : "数据库错误";
        sqlite3_free(err);
        throw std::runtime_error(msg);
    }
}

// RAII 预处理语句。
class Stmt {
public:
    Stmt(sqlite3* db, const char* sql) : st_(nullptr) {
        if (sqlite3_prepare_v2(db, sql, -1, &st_, nullptr) != SQLITE_OK)
            throw std::runtime_error(sqlite3_errmsg(db));
    }
    ~Stmt() {
        if (st_)
            sqlite3_finalize(st_);
    }
    sqlite3_stmt* get() const { return st_; }

private:
    sqlite3_stmt* st_;
};

void bindText(sqlite3* db, sqlite3_stmt* st, int idx, const std::string& s) {
    if (sqlite3_bind_text(st, idx, s.c_str(), static_cast<int>(s.size()),
                          SQLITE_TRANSIENT) != SQLITE_OK)
        throw std::runtime_error(sqlite3_errmsg(db));
}

std::string columnText(sqlite3_stmt* st, int col) {
    const unsigned char* p = sqlite3_column_text(st, col);
    return p ? std::string(reinterpret_cast<const char*>(p)) : std::string();
}

// 生成 Argon2id passhash（交互档），失败抛 runtime_error。
std::string hashPassword(const std::string& password) {
    const std::size_t buflen = crypto_pwhash_strbytes();
    std::string out(buflen, '\0');
    const int rc = crypto_pwhash_str(
        &out[0], password.c_str(), static_cast<unsigned long long>(password.size()),
        crypto_pwhash_opslimit_interactive(), crypto_pwhash_memlimit_interactive());
    if (rc != 0)
        throw std::runtime_error("密码处理失败");
    out.resize(std::strlen(out.c_str()));
    return out;
}

bool verifyPassword(const std::string& hash, const std::string& password) {
    return crypto_pwhash_str_verify(
               hash.c_str(), password.c_str(),
               static_cast<unsigned long long>(password.size())) == 0;
}

Json::Value userJson(sqlite3_int64 uid, const std::string& name,
                     const std::string& avatar) {
    Json::Value u(Json::objectValue);
    u["uid"] = std::to_string(uid);
    u["name"] = name;
    u["avatar"] = avatar;
    return u;
}

Json::Value dataWithUser(sqlite3_int64 uid, const std::string& name,
                         const std::string& avatar) {
    Json::Value data(Json::objectValue);
    data["user"] = userJson(uid, name, avatar);
    return data;
}

Json::Value doRegister(sqlite3* db, const Json::Value& req) {
    const std::string name = trim(req.get("name", "").asString());
    const std::string avatar = req.get("avatar", "").asString();
    const std::string password = req.get("password", "").asString();

    const int nl = utf8Len(name);
    if (nl < 1 || nl > kNameMax)
        throw std::invalid_argument("昵称需为 1-24 字符");
    if (!validAvatar(avatar))
        throw std::invalid_argument("头像无效");
    if (password.size() < kPassMin || password.size() > kPassMax)
        throw std::invalid_argument("密码需为 8-128 字节");

    const std::string hash = hashPassword(password);
    Stmt st(db, "INSERT INTO users(name,avatar,passhash) VALUES(?,?,?)");
    bindText(db, st.get(), 1, name);
    bindText(db, st.get(), 2, avatar);
    bindText(db, st.get(), 3, hash);
    if (sqlite3_step(st.get()) != SQLITE_DONE)
        throw std::runtime_error(sqlite3_errmsg(db));

    return dataWithUser(sqlite3_last_insert_rowid(db), name, avatar);
}

Json::Value doLogin(sqlite3* db, const Json::Value& req) {
    const std::string uid = req.get("uid", "").asString();
    const std::string password = req.get("password", "").asString();
    const sqlite3_int64 id = parseUid(uid);
    if (password.size() < kPassMin || password.size() > kPassMax)
        throw std::invalid_argument("账号或密码错误");

    Stmt st(db, "SELECT name,avatar,passhash FROM users WHERE uid=?");
    if (sqlite3_bind_int64(st.get(), 1, id) != SQLITE_OK)
        throw std::runtime_error(sqlite3_errmsg(db));
    if (sqlite3_step(st.get()) != SQLITE_ROW)
        throw std::invalid_argument("账号或密码错误");

    const std::string name = columnText(st.get(), 0);
    const std::string avatar = columnText(st.get(), 1);
    const std::string hash = columnText(st.get(), 2);
    if (!verifyPassword(hash, password))
        throw std::invalid_argument("账号或密码错误");

    return dataWithUser(id, name, avatar);
}

Json::Value doProfile(sqlite3* db, const std::string& uid, const Json::Value& req) {
    if (uid.empty())
        throw std::invalid_argument("未登录");
    const sqlite3_int64 id = parseUid(uid);
    const std::string name = trim(req.get("name", "").asString());
    const std::string avatar = req.get("avatar", "").asString();

    const int nl = utf8Len(name);
    if (nl < 1 || nl > kNameMax)
        throw std::invalid_argument("昵称需为 1-24 字符");
    if (!validAvatar(avatar))
        throw std::invalid_argument("头像无效");

    Stmt st(db, "UPDATE users SET name=?,avatar=? WHERE uid=?");
    bindText(db, st.get(), 1, name);
    bindText(db, st.get(), 2, avatar);
    if (sqlite3_bind_int64(st.get(), 3, id) != SQLITE_OK)
        throw std::runtime_error(sqlite3_errmsg(db));
    if (sqlite3_step(st.get()) != SQLITE_DONE)
        throw std::runtime_error(sqlite3_errmsg(db));
    if (sqlite3_changes(db) != 1)
        throw std::invalid_argument("用户不存在");

    return dataWithUser(id, name, avatar);
}

Json::Value doUser(sqlite3* db, const std::string& uid, const Json::Value& req) {
    if (uid.empty())
        throw std::invalid_argument("未登录");
    const std::string target = req.get("uid", "").asString();
    Json::Value data(Json::objectValue);
    data["user"] = getUser(db, target);
    return data;
}

} // namespace

void initAccounts(sqlite3* db) {
    execSql(db, "BEGIN");
    try {
        execSql(db,
                "CREATE TABLE IF NOT EXISTS users("
                "uid INTEGER PRIMARY KEY AUTOINCREMENT,"
                "name TEXT NOT NULL,"
                "avatar TEXT NOT NULL,"
                "passhash TEXT NOT NULL)");
        // 账号从 100001 起：仅在尚无序列记录时把起点置为 100000，已有账号不回收。
        execSql(db,
                "INSERT OR IGNORE INTO sqlite_sequence(name,seq) "
                "SELECT 'users',100000 WHERE NOT EXISTS(SELECT 1 FROM sqlite_sequence WHERE name='users')");
        execSql(db, "COMMIT");
    } catch (...) {
        try {
            execSql(db, "ROLLBACK");
        } catch (...) {
        }
        throw;
    }
}

Json::Value getUser(sqlite3* db, const std::string& uid) {
    const sqlite3_int64 id = parseUid(uid);
    Stmt st(db, "SELECT name,avatar FROM users WHERE uid=?");
    if (sqlite3_bind_int64(st.get(), 1, id) != SQLITE_OK)
        throw std::runtime_error(sqlite3_errmsg(db));
    if (sqlite3_step(st.get()) != SQLITE_ROW)
        throw std::invalid_argument("用户不存在");
    return userJson(id, columnText(st.get(), 0), columnText(st.get(), 1));
}

Json::Value accounts(sqlite3* db, const std::string& uid, const Json::Value& req) {
    const std::string op = req.get("op", "").asString();
    if (op == "register")
        return doRegister(db, req);
    if (op == "login")
        return doLogin(db, req);
    if (op == "profile")
        return doProfile(db, uid, req);
    if (op == "user")
        return doUser(db, uid, req);
    throw std::invalid_argument("未知操作");
}

} // namespace relay
