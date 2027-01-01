#include <drogon/drogon.h>
#include "security.h"
#include "ai_http.hpp"
#include <cstdlib>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <iostream>
#include <string>

int main(int argc, char** argv) {
    const bool testing = argc == 2 && std::string(argv[1]) == "--test-server";
    if (testing && (!std::getenv("RELAY_DB") || !std::getenv("RELAY_KEYS"))) return 2;
    if (!ai::http::initialize()) return 3;
    umask(0077);
    security::testing = testing;
    if (!testing) {
        security::secret("chat.key");
        security::secret("api.key");
    }
    const int port = testing ? 8091 : 8090;
    std::cout << "Panpan server listening on 127.0.0.1:" << port <<
                 " (websocket /v2/ws)"
              << std::endl;
    // ACKs and live pushes often arrive as adjacent small TLS records.
    drogon::app().setAfterAcceptSockOptCallback([](int fd) {
        const int enabled = 1;
        if (setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &enabled, sizeof(enabled)) != 0)
            std::cerr << "TCP_NODELAY unavailable" << std::endl;
    });
    if (testing) drogon::app().addListener("127.0.0.1", port);
    else drogon::app().addListener("127.0.0.1", port, true,
        security::path("server.crt"), security::path("server.key"));
    // WebSocket-only service. Never expose files in the working directory.
    drogon::app().setDocumentRoot("/dev/null").setFileTypes({});
    drogon::app().run();
    return 0;
}
