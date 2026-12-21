# RelayChat 轻聊 —— 根 CMakeLists.txt（gateway 分工维护）
#
# 目标 relaychat：
#   - 原 /ws 与 AI：server/main.cpp、server/ai.cpp
#   - V2 账号聊天 /v2/ws：server/v2/gateway.cpp（gateway 分工）
#     + server/v2/accounts.{h,cpp}（accounts 分工）
#     + server/v2/chat.{h,cpp}（chat 分工）
#   - V3 增量：server/v2/files.{h,cpp}（files 分工）、server/v2/bots.{h,cpp}（bots 分工）
# gateway 只负责纳入编译与链接；accounts/chat/files/bots 源文件由各自分工并行写入。

cmake_minimum_required(VERSION 3.16)

# 启用 C：供 SQLite3 amalgamation（sqlite3.c）编译。
project(relaychat LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_package(Drogon CONFIG REQUIRED)
find_package(Threads REQUIRED)

# ---- SQLite3：优先系统库，缺失用 coderound 的 amalgamation ----
find_package(SQLite3)
if(NOT SQLite3_FOUND)
    set(SQLITE_AMALGAMATION "$ENV{HOME}/coderound-i1/sqlite/sqlite3.c")
    if(NOT EXISTS "${SQLITE_AMALGAMATION}")
        message(FATAL_ERROR "未找到系统 SQLite3，且缺少 ${SQLITE_AMALGAMATION}")
    endif()
endif()

# ---- libsodium：WSL 仅有 libsodium.so.23（无开发头，accounts 自行 extern 声明）----
find_library(SODIUM_LIBRARY NAMES sodium libsodium.so.23)
if(NOT SODIUM_LIBRARY)
    message(FATAL_ERROR "未找到 libsodium（sodium 或 libsodium.so.23）")
endif()

add_executable(relaychat
    server/main.cpp
    server/ai.cpp
    server/v2/accounts.cpp
    server/v2/chat.cpp
    server/v2/files.cpp
    server/v2/bots.cpp
    server/v2/configs.cpp
    server/v2/gateway.cpp
)

if(SQLite3_FOUND)
    target_include_directories(relaychat PRIVATE ${SQLite3_INCLUDE_DIRS})
    target_link_libraries(relaychat PRIVATE SQLite::SQLite3)
else()
    get_filename_component(SQLITE_AMALGAMATION_DIR "${SQLITE_AMALGAMATION}" DIRECTORY)
    target_sources(relaychat PRIVATE "${SQLITE_AMALGAMATION}")
    target_include_directories(relaychat PRIVATE "${SQLITE_AMALGAMATION_DIR}")
    target_link_libraries(relaychat PRIVATE ${CMAKE_DL_LIBS})
endif()

target_include_directories(relaychat PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/server)

target_link_libraries(relaychat PRIVATE
    Drogon::Drogon
    Threads::Threads
    ${SODIUM_LIBRARY}
)
