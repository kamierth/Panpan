#pragma once

// RelayChat 轻聊 —— AI 分工文件
// 仅声明全局 namespace ai 的两个接口，供 server/main.cpp 调用。
// 实现见 ai.cpp。

#include <functional>
#include <string>

namespace ai {

// 服务是否具备回答能力：已配置非空 DEEPSEEK_API_KEY，且系统 PATH 中能找到 curl。
bool ready();

// 提交一次 AI 提问（prompt 为角色指令，text 为问题）。
// 非阻塞：
//   - 未就绪、队列已满或回调为空时返回 false，且不调用 done；
//   - 成功入队返回 true，随后后台恰好回调一次 done(ok, answer)：
//       ok == true  时 answer 为回答文本；
//       ok == false 时 answer 为中文安全提示（不含密钥/prompt 等敏感信息）。
bool submit(std::string prompt, std::string text,
            std::function<void(bool, std::string)> done);

} // namespace ai
