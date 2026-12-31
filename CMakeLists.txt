cmake_minimum_required(VERSION 3.16)

project(relaychat LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_package(Drogon CONFIG REQUIRED)
find_package(Threads REQUIRED)
find_package(OpenSSL REQUIRED)
find_package(CURL 7.85 REQUIRED)

find_path(CIPHER_INCLUDE sqlite3.h PATH_SUFFIXES sqlcipher REQUIRED)
find_library(CIPHER_LIBRARY sqlcipher REQUIRED)
# ---- libsodium：WSL 仅有 libsodium.so.23（无开发头，accounts 自行 extern 声明）----
find_library(SODIUM_LIBRARY NAMES sodium libsodium.so.23)
if(NOT SODIUM_LIBRARY)
    message(FATAL_ERROR "未找到 libsodium（sodium 或 libsodium.so.23）")
endif()

add_executable(relaychat
    server/main.cpp
    server/ai.cpp
    server/ai_http.cpp
    server/v2/recovery.cpp
    server/v2/accounts.cpp
    server/v2/chat.cpp
    server/v2/files.cpp
    server/v2/bots.cpp
    server/v2/memory.cpp
    server/v2/configs.cpp
    server/v2/gateway.cpp
)

target_include_directories(relaychat BEFORE PRIVATE ${CIPHER_INCLUDE})
target_compile_definitions(relaychat PRIVATE SQLITE_HAS_CODEC)
target_link_libraries(relaychat PRIVATE ${CIPHER_LIBRARY})

target_include_directories(relaychat PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/server)

target_link_libraries(relaychat PRIVATE
    Drogon::Drogon
    Threads::Threads
    CURL::libcurl
    OpenSSL::Crypto
    ${SODIUM_LIBRARY}
)
