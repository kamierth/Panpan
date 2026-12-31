#pragma once
#include <atomic>
#include <functional>
#include <string>
#include <string_view>

namespace ai::http {
enum class Result { ok, canceled, timeout, failed };
using Sink = std::function<bool(std::string_view)>;

// Initialize before starting Drogon or AI workers.
bool initialize();
Result post(const char* url, const std::string& pinned, const std::string& auth,
            const std::string& body, const std::atomic_bool* cancel, const Sink& sink);
}
