cmake_minimum_required(VERSION 3.21)

project(RelayChat VERSION 1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 REQUIRED COMPONENTS Gui Quick QuickControls2 WebSockets)

qt_standard_project_setup()

qt_add_executable(RelayChat WIN32
    main.cpp
    markdownstyle.h
    live/bridge.cpp live/bridge.h
    window/framelesshelper.h
    window/framelesshelper.cpp
    mock/previewmessagemodel.h
    mock/previewmessagemodel.cpp
    mock/mockchatbackend.h
    mock/mockchatbackend.cpp
)

# 新版模块化 Fluent & Craft 无边框 UI 资源树
file(GLOB avatars CONFIGURE_DEPENDS "qml/assets/people/*")
qt_add_resources(RelayChat "fluent_ui"
    PREFIX "/ui"
    BASE "qml"
    FILES
        ${avatars}
        qml/assets/brand/icon.png
        qml/assets/brand/mascot.png
        qml/assets/brand/RelayChat.ico
        qml/components/AvatarItem.qml
        qml/components/LocalMockStore.qml
        qml/Main.qml
        qml/components/PanTip.qml
        qml/components/MessageMenu.qml
        qml/components/LiveStore.qml
        qml/components/GenerationStore.qml
        qml/components/DeliveryQueue.qml
        qml/theme/qmldir
        qml/theme/Theme.qml
        qml/components/LucideIcon.qml
        qml/components/WindowTitleBar.qml
        qml/components/ConnectionBanner.qml
        qml/components/DesktopContextMenu.qml
        qml/components/CodeBlockItem.qml
        qml/components/RoleMentionPopup.qml
        qml/components/ChatMarkdown.js
        qml/components/MessageDelegate.qml
        qml/components/ComposerBar.qml
        qml/views/JoinView.qml
        qml/views/AccountView.qml
        qml/views/LeftSidebarPane.qml
        qml/views/ChatWorkspaceView.qml
        qml/views/RoleManagerDialog.qml
        qml/views/SettingsDialog.qml
)

target_link_libraries(RelayChat PRIVATE
    Qt6::Gui
    Qt6::Quick
    Qt6::QuickControls2
    Qt6::WebSockets
)

if(WIN32)
    target_sources(RelayChat PRIVATE appicon.rc)
    set_source_files_properties(appicon.rc PROPERTIES OBJECT_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/qml/assets/brand/RelayChat.ico")
    target_link_libraries(RelayChat PRIVATE dwmapi iphlpapi ws2_32)
endif()

set_target_properties(RelayChat PROPERTIES
    OUTPUT_NAME Panpan
    WIN32_EXECUTABLE TRUE
)
