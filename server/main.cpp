#include <drogon/drogon.h>
#include <cstdlib>
#include <iostream>
#include <string>

int main(int argc, char** argv) {
    const bool testing = argc == 2 && std::string(argv[1]) == "--test-server";
    if (testing && (!std::getenv("RELAY_DB") || !std::getenv("RELAY_KEYS"))) return 2;
    const int port = testing ? 8091 : 8090;
    std::cout << "Panpan server listening on 127.0.0.1:" << port <<
                 " (websocket /v2/ws)"
              << std::endl;
    drogon::app().addListener("127.0.0.1", port);
    // WebSocket-only service. Never expose files in the working directory.
    drogon::app().setDocumentRoot("/dev/null").setFileTypes({});
    drogon::app().run();
    return 0;
}
