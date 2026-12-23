#pragma once

// RelayChat 轻聊 V3 —— files 分工文件
// 文件传输：beginFile / partFile / finishFile / readFile。
// 仅声明 namespace relay 的以下接口，实现见 files.cpp，供 gateway 调用。
// 与 accounts/chat 一样运行于 gateway 独占的后台串行线程，本模块不自行开线程。
//
// 存储约定：SQLite 分块持久化标准 base64 字符串；每块原始 24576 字节，最后一块可短。
// 服务端只保存文件名与分块内容，绝不读写客户端文件系统路径。

#include <json/json.h>
#include <sqlite3.h>

#include <string>
#include <vector>

namespace relay {

// 建表与索引（幂等）：files、file_parts。应在 initChat 之后调用；顺带清理过期在途文件。
void initFiles(sqlite3* db);

// 处理文件类请求（beginFile/partFile/finishFile/readFile），返回成功响应的 data 对象。
//   - uid：已认证的当前用户（十进制字符串）；
//   - req：完整请求 JSON（含 op 与各参数）；
//   - recipients：仅 finishFile 成功时被填充为全部接收者 uid（含本人），
//     供 gateway 向在线连接推送；其余操作保持为空。
// 业务错误抛 std::invalid_argument(中文)，其他异常抛 std::runtime_error。
Json::Value files(sqlite3* db, const std::string& uid,
                  const Json::Value& req, std::vector<std::string>& recipients);

// 为 history 返回的 messages 数组（data["messages"]）中携带文件的每条消息补上
// file 字段：{fid,name,size,image}。messages 为 Json 数组，按 mid 关联已完成文件。
void attachFiles(sqlite3* db, Json::Value& messages);

// 读取群（含私聊 AI 群）内已完成上传的图片附件，返回 data:<mime>;base64,<b64>。
// 校验 kind='group'、target=gid、state=1、image=1，并按魔数校验图片格式。
// 图片不存在/无权访问/格式不支持时抛 std::invalid_argument(中文)。
std::string readGroupImageDataUrl(sqlite3* db, sqlite3_int64 gid, sqlite3_int64 fid);

}  // namespace relay
