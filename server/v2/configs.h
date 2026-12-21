#pragma once

// RelayChat 轻聊 V3 —— configs 分工文件
// 仅声明 namespace relay 的 AI 配置模块接口，供 gateway 调用；实现见 configs.cpp。
// 与 accounts/chat/bots 一样运行于 gateway 独占的后台串行线程，本模块不自行开线程。
//
// 密钥与聊天数据分离：configs 表（cid/uid/name/provider/model/effort）存于聊天库，
// key 存于独立的密钥库（默认 ~/.relaychat-keys.sqlite3，0600，可用 RELAY_KEYS 覆盖），
// 由 initConfigs attach 到同一连接、不影响聊天原库备份。

#include "../ai.hpp"

#include <json/json.h>
#include <sqlite3.h>

#include <string>

namespace relay {

// 建 configs 表（幂等）并 attach 独立密钥库（默认 ~/.relaychat-keys.sqlite3，0600）。
// 失败抛 std::runtime_error。
void initConfigs(sqlite3* db);

// 处理配置请求（configs/saveConfig/deleteConfig），成功返回 data：
//   {"configs":[{cid,name,provider,model,effort}, ...]}，绝不包含 key。
//   - saveConfig：cid 可选，缺省为新建（必须带 key），给 cid 为更新（key 可留空保留原值）；
//   - deleteConfig：{cid}，若已被 bots.cid 引用则拒绝删除。
//   - 仅能操作当前 uid 名下的配置。
// 业务错误抛 std::invalid_argument(中文)，其他异常抛 std::runtime_error。
Json::Value configs(sqlite3* db, const std::string& uid, const Json::Value& req);

// 读取 uid 名下的 cid 配置（含 key），供 gateway 调用 ai::submitConfigured。
// 不存在抛 std::invalid_argument(中文)。
ai::Config getConfig(sqlite3* db, const std::string& uid, const std::string& cid);

}  // namespace relay
