#pragma once

// RelayChat 轻聊 V2 —— accounts 分工文件
//
// 账号体系：register / login / profile / user。
// 仅声明以下三个接口，实现见 accounts.cpp，供 gateway 与 chat 复用。

#include <json/json.h>
#include <sqlite3.h>

#include <string>

namespace relay {

// 初始化 users 表（幂等），并把账号自增序列起点置为 100000，使首个账号为 100001。
// 失败抛 std::runtime_error。
void initAccounts(sqlite3* db);

// 处理一个账号请求，成功返回 data（形如 {"user":{uid,name,avatar}}）。
// uid 为当前在线身份的账号字符串，register/login 阶段由调用方传空串。
// 业务错误抛 std::invalid_argument(中文)，其他异常（SQLite/libsodium）抛
// std::runtime_error，由 gateway 对外统一显示通用错误。
Json::Value accounts(sqlite3* db, const std::string& uid, const Json::Value& req);

// 查询单个用户，返回 {"uid","name","avatar"}；不存在抛 std::invalid_argument(中文)。
Json::Value getUser(sqlite3* db, const std::string& uid);

} // namespace relay
