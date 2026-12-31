#pragma once

// RelayChat 轻聊 —— AI 分工文件
// 仅声明全局 namespace ai 的接口，供 server/main.cpp 调用。
// 实现见 ai.cpp。

#include <atomic>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace ai {

// 一次 AI 调用的配置，密钥直接随请求传入，不依赖环境变量。
struct Config {
  std::string provider;
  std::string model;     // 模型名；为空时使用该 provider 的默认模型
  std::string effort;    // "default" | "none" | "low" | "medium" | "high" | "max"
  std::string baseUrl;
  bool probe = false;
  std::string key;       // API 密钥（仅经匿名管道进入请求头，不落盘、不进命令行）
};

// 一条多轮对话消息（role 取值 system/user/assistant）。
struct Message {
  std::string role;
  std::string content;
  std::vector<std::string> imageDataUrls;  // 可选：data:image/...;base64,...
};

// 判断当前服务商与模型是否支持多模态图片输入。
bool supportsVision(const std::string& provider, const std::string& model);

// 服务是否具备回答能力：已配置非空 DEEPSEEK_API_KEY，且系统 PATH 中能找到 curl。
// （仅用于旧版 submit 的就绪判断。）
void validateBase(const std::string& provider, const std::string& base);
bool ready();

// 旧版接口：从环境变量 DEEPSEEK_API_KEY / DEEPSEEK_MODEL 读取配置，固定使用 deepseek。
// 非阻塞：
//   - 未就绪、队列已满或回调为空时返回 false，且不调用 done；
//   - 成功入队返回 true，随后后台恰好回调一次 done(ok, answer)：
//       ok == true  时 answer 为回答文本；
//       ok == false 时 answer 为中文安全提示（不含密钥/prompt 等敏感信息）。
bool submit(std::string prompt, std::string text,
            std::function<void(bool, std::string)> done);

// 新版接口：使用显式 Config（密钥由调用方提供，不依赖环境变量）。
// 语义与 submit 一致：非阻塞，失败返回 false 不回调，成功后台恰好回调一次。
bool submitConfigured(Config config, std::string prompt, std::string text,
                      std::function<void(bool, std::string)> done);

// 多轮对话接口：直接提交消息序列，用于携带完整上下文（历史 + 摘要）。
// 语义与 submit / submitConfigured 一致：非阻塞，失败返回 false 不回调，
// 成功后台恰好回调一次 done(ok, answer)。
using Delta = std::function<void(const std::string&)>;
bool submitMessages(std::vector<Message> messages,
                    std::function<void(bool, std::string)> done,
                    Delta delta = {},
                    std::shared_ptr<std::atomic_bool> cancel = {});
bool submitConfiguredMessages(Config config, std::vector<Message> messages,
                              std::function<void(bool, std::string)> done,
                              Delta delta = {},
                              std::shared_ptr<std::atomic_bool> cancel = {});

} // namespace ai
