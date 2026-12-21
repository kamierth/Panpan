#pragma once

// RelayChat 轻聊 V3 —— bots 分工文件
// 仅声明 namespace relay 的机器人模块接口，供 gateway 调用；实现见 bots.cpp。
// 与 accounts/chat 一样运行于 gateway 独占的后台串行线程，本模块不自行开线程。

#include <json/json.h>
#include <sqlite3.h>

#include <string>
#include <vector>

namespace relay {

// 建表与索引（幂等）；应在 initAccounts / initChat 之后调用。
void initBots(sqlite3* db);

// 处理机器人请求（bots/addBot/removeBot/askBot），返回成功响应的 data 对象。
//   - uid：已认证的当前用户（十进制字符串）；
//   - req：完整请求 JSON（含 op 与各参数）；
//   - recipients：仅 askBot 成功时被填充为群内全部接收者 uid（含本人），
//     供 gateway 广播提问；其余操作保持为空。
//   - askBot 返回 {message,prompt,botName,botAvatar}，其中 prompt 仅供 gateway
//     内部调用 ai::submit 使用，绝不可下发给客户端或他人。
// 业务错误抛 std::invalid_argument(中文)，其他异常抛 std::runtime_error。
Json::Value bots(sqlite3* db, const std::string& uid, const Json::Value& req,
                 std::vector<std::string>& recipients);

// 写入机器人回答并返回 {message}，由 gateway 在 AI 回调回到同一 DB 线程后调用。
//   - req：触发该回答的原始 askBot 请求（含 gid/bid）；
//   - answer：AI 生成的回答文本，写入 messages，sender 取负数 bid，from 为负数
//     字符串，name/avatar 取自机器人资料；
//   - recipients：成功时被填充为群内全部接收者 uid，供 gateway 广播回答。
Json::Value botReply(sqlite3* db, const std::string& uid, const Json::Value& req,
                     const std::string& answer, std::vector<std::string>& recipients);

}  // namespace relay
