# RelayChat 轻聊 —— 根 CMakeLists.txt（server 分工）
#
# 目标 relaychat：server/main.cpp（Drogon WebSocket 服务）+ server/ai.cpp（AI 接口实现）。
# ai.hpp / ai.cpp 由 ai 分工写入，此处仅纳入编译与链接。

cmake_minimum_required(VERSION 3.16)

project(relaychat LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_package(Drogon CONFIG REQUIRED)
find_package(Threads REQUIRED)

add_executable(relaychat
    server/main.cpp
    server/ai.cpp
)

target_include_directories(relaychat PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/server)

target_link_libraries(relaychat PRIVATE
    Drogon::Drogon
    Threads::Threads
)
