#pragma once

// RelayChat 轻聊 V2 —— chat 分工文件
// 仅声明 namespace relay 的聊天模块接口，供 gateway 调用；实现见 chat.cpp。
// 与 accounts 一样运行于 gateway 独占的后台串行线程，本模块不自行开线程。

#include <json/json.h>
#include <sqlite3.h>

#include <string>
#include <vector>

namespace relay {

// 建表与索引（幂等），并让群 id 从 200001 起分配；应在 initAccounts 之后调用。
void initChat(sqlite3* db);

// 处理聊天类请求（create/join/group/list/send/history），返回成功响应的 data 对象。
//   - uid：已认证的当前用户（十进制字符串）；
//   - req：完整请求 JSON（含 op 与各参数）；
//   - recipients：仅 send 成功时被填充为全部接收者 uid（含本人），
//     供 gateway 向在线连接推送；其余操作保持为空。
// 业务错误抛 std::invalid_argument(中文)，其他异常抛 std::runtime_error。
Json::Value chat(sqlite3* db, const std::string& uid,
                 const Json::Value& req, std::vector<std::string>& recipients);

// 写入一条群系统通知消息（sender=0, name="system", avatar="default"），
// 填充全部群成员 uid 到 recipients，并返回该消息 JSON 对象。
Json::Value addGroupSystemNotice(sqlite3* db, sqlite3_int64 gid,
                                 const std::string& text,
                                 std::vector<std::string>& recipients);

}  // namespace relay
