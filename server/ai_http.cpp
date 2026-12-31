#include "ai_http.hpp"
#include <curl/curl.h>
#include <memory>

namespace ai::http {
namespace {
using Multi = std::unique_ptr<CURLM, decltype(&curl_multi_cleanup)>;
using Easy = std::unique_ptr<CURL, decltype(&curl_easy_cleanup)>;

struct List {
    curl_slist* head = nullptr;
    ~List() { curl_slist_free_all(head); }
    bool append(const char* s) {
        auto* next = curl_slist_append(head, s);
        if (!next) return false;
        head = next;
        return true;
    }
};

size_t receive(char* bytes, size_t size, size_t count, void* context) noexcept {
    const auto length = size * count;
    try {
        const auto& sink = *static_cast<const Sink*>(context);
        return sink({bytes, length}) ? length : 0;
    } catch (...) {
        return 0; // Never unwind through libcurl.
    }
}

Result perform(CURLM* pool, CURL* request, const std::atomic_bool* cancel) {
    if (curl_multi_add_handle(pool, request) != CURLM_OK) return Result::failed;
    struct Detach {
        CURLM* pool;
        CURL* request;
        ~Detach() { curl_multi_remove_handle(pool, request); }
    } detach{pool, request};

    int running = 0;
    while (!cancel || !cancel->load()) {
        if (curl_multi_perform(pool, &running) != CURLM_OK) return Result::failed;
        int pending = 0;
        while (auto* event = curl_multi_info_read(pool, &pending)) {
            if (event->msg != CURLMSG_DONE || event->easy_handle != request) continue;
            switch (event->data.result) {
                case CURLE_OK: return Result::ok;
                case CURLE_OPERATION_TIMEDOUT: return Result::timeout;
                default: return Result::failed;
            }
        }
        if (!running || curl_multi_poll(pool, nullptr, 0, 100, nullptr) != CURLM_OK)
            return Result::failed;
    }
    return Result::canceled;
}
} // namespace

bool initialize() {
    struct Runtime {
        bool ready = curl_global_init(CURL_GLOBAL_DEFAULT) == CURLE_OK;
        ~Runtime() { if (ready) curl_global_cleanup(); }
    };
    static Runtime runtime;
    return runtime.ready;
}

Result post(const char* url, const std::string& pinned, const std::string& auth,
            const std::string& body, const std::atomic_bool* cancel, const Sink& sink) {
    // Each worker keeps only the built-in providers' connection pool. Pinned
    // custom endpoints get an isolated DNS and connection cache per request.
    thread_local Multi shared(curl_multi_init(), curl_multi_cleanup);
    Multi isolated(pinned.empty() ? nullptr : curl_multi_init(), curl_multi_cleanup);
    auto* pool = pinned.empty() ? shared.get() : isolated.get();
    List headers, resolve;
    Easy req(curl_easy_init(), curl_easy_cleanup);
    if (!pool || !req || !headers.append("Content-Type: application/json") ||
        !headers.append(auth.c_str())) return Result::failed;
    auto set = [&](CURLoption key, auto value) {
        return curl_easy_setopt(req.get(), key, value) == CURLE_OK;
    };
    if (!set(CURLOPT_URL, url) || !set(CURLOPT_PROTOCOLS_STR, "https") ||
        !set(CURLOPT_NOSIGNAL, 1L) || !set(CURLOPT_TIMEOUT, 120L) ||
        !set(CURLOPT_CONNECTTIMEOUT, 20L) || !set(CURLOPT_HTTPHEADER, headers.head) ||
        !set(CURLOPT_POSTFIELDSIZE_LARGE, static_cast<curl_off_t>(body.size())) ||
        !set(CURLOPT_POSTFIELDS, body.data()) || !set(CURLOPT_WRITEFUNCTION, receive) ||
        !set(CURLOPT_WRITEDATA, &sink)) return Result::failed;
    if (!pinned.empty() && (!resolve.append(pinned.c_str()) ||
        !set(CURLOPT_NOPROXY, "*") || !set(CURLOPT_RESOLVE, resolve.head))) return Result::failed;
    return perform(pool, req.get(), cancel);
}
} // namespace ai::http
