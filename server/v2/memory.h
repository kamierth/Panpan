#pragma once

// RelayChat 轻聊 V5 —— memory 分工文件
// 仅声明 namespace relay 的记忆模块接口，供 gateway 调用；实现见 memory.cpp。
// 与 accounts/chat/bots 一样运行于 gateway 独占的后台串行线程，本模块不自行开线程。

#include "../ai.hpp"

#include <json/json.h>
#include <sqlite3.h>

#include <string>
#include <vector>

namespace relay {

// 建 bot_memory 表（幂等）；应在 initBots 之后调用。
void initMemory(sqlite3* db);

// 轻量 UTF-8 token 估算：CJK 码点约 1.5 token、ASCII 字节约 0.25 token，
// 无外部重依赖；消息级开销由调用方按条加 kMessageOverhead。
double estimateTokens(const std::string& text);

// 组装 askBot 的多轮上下文（system + 历史滑动窗口 + 最终 user），返回消息序列。
// questionMid 为刚写入的提问消息 mid（从历史中排除）；askerName 仅多人群聊用于前缀。
std::vector<ai::Message> assembleContext(sqlite3* db, sqlite3_int64 gid,
                                         sqlite3_int64 bid,
                                         const std::string& prompt,
                                         sqlite3_int64 questionMid,
                                         const std::string& askerName,
                                         const std::string& question);

// 返回 botMemory / clearBotMemory / compactBot 共用的 memory 内层对象。
Json::Value memoryView(sqlite3* db, sqlite3_int64 gid, sqlite3_int64 bid,
                       bool compacting);

// 处理 botMemory / clearBotMemory 请求，返回成功响应的 data 对象。
// compacting 为 gateway 传入的当前压缩状态（供 memoryView 回显）。
Json::Value memory(sqlite3* db, const std::string& uid, const Json::Value& req,
                   bool compacting);

// 校验 compactBot：群主权限 + 机器人存在 + 至少 4 条未压缩消息；否则抛中文业务错误。
void validateCompact(sqlite3* db, const std::string& uid, sqlite3_int64 gid,
                     sqlite3_int64 bid);

// 一次压缩任务：保留最新 keepCount 条未压缩消息，其余折叠进摘要。
struct CompactionJob {
  bool hasWork = false;
  sqlite3_int64 untilMid = 0;            // 压缩完成后写入 summarized_until_mid
  std::string ownerUid;                  // 群主 uid（供 gateway 取配置）
  std::string cid;                       // 机器人配置 id，空串表示默认 DeepSeek
  std::vector<ai::Message> messages;     // 送给 AI 的压缩请求（system + user）
};
CompactionJob prepareCompaction(sqlite3* db, sqlite3_int64 gid,
                                sqlite3_int64 bid, int keepCount);

// 未压缩消息统计（mid > max(clear_after_mid, summarized_until_mid)）。
struct Stats {
  sqlite3_int64 count = 0;
  double tokens = 0.0;
};
Stats uncompressedStats(sqlite3* db, sqlite3_int64 gid, sqlite3_int64 bid);

// 压缩完成后持久化摘要（trim + 截断到 1200 码点）；摘要为空则不推进，避免丢失上下文。
void saveSummary(sqlite3* db, sqlite3_int64 gid, sqlite3_int64 bid,
                 sqlite3_int64 untilMid, const std::string& summary);

// 群成员 uid 列表（供 gateway 广播 botMemoryChanged）。
std::vector<std::string> groupMemberUids(sqlite3* db, sqlite3_int64 gid);

}  // namespace relay
