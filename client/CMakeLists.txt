cmake_minimum_required(VERSION 3.21)

project(RelayChat VERSION 1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 REQUIRED COMPONENTS Quick QuickControls2 WebSockets)

qt_standard_project_setup()

qt_add_executable(RelayChat WIN32
    main.cpp
    chatclient.h
    chatclient.cpp
    messagemodel.h
    messagemodel.cpp
)

qt_add_resources(RelayChat "qml"
    PREFIX "/"
    FILES
        Main.qml
        RoleEditor.qml
)

target_link_libraries(RelayChat PRIVATE
    Qt6::Quick
    Qt6::QuickControls2
    Qt6::WebSockets
)

set_target_properties(RelayChat PROPERTIES
    WIN32_EXECUTABLE TRUE
)

option(RELAY_QA "Build the offscreen Web/Qt interoperability probe" OFF)
if(RELAY_QA)
    qt_add_executable(RelayProbe ../qa/qt_probe.cpp chatclient.cpp messagemodel.cpp)
    target_include_directories(RelayProbe PRIVATE .)
    qt_add_resources(RelayProbe "probe" PREFIX "/" FILES Main.qml RoleEditor.qml)
    target_link_libraries(RelayProbe PRIVATE Qt6::Quick Qt6::QuickControls2 Qt6::WebSockets)
endif()
