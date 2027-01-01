import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import "theme"
import "components"
import "views"

ApplicationWindow {
    id: window
    visible: true
    width: 1060
    height: 700
    minimumWidth: 620
    minimumHeight: 500
    title: Qt.application.arguments.indexOf("--cloud") >= 0 ? "Panpan · 云端测试" : "Panpan"
    flags: Qt.Window | Qt.FramelessWindowHint
    color: "transparent"

    property bool reviewAccount: false
    property bool showPreviewTools: false
    LocalMockStore { id: previewData; backend: mockBackend }
    LiveStore { id: realData }
    readonly property var localData: demoMode ? previewData : realData

    // 供自动化自我视觉审查调用的场景切换钩子
    function setReviewState(stateKey) {
        roleDialog.close(); workspaceView.panel = ""; workspaceView.resetPreview()
        settingsDialog.close();
        reviewAccount = stateKey === "account"
        Theme.darkMode = false; localData.authenticated = !reviewAccount && stateKey !== "join_view";

        if (stateKey === "config") workspaceView.openConfigs()
        else if (stateKey === "bot") workspaceView.newBot(true)
        else if (stateKey === "menu") workspaceView.previewMenu()
        else if (stateKey === "profile") { workspaceView.editProfile() }
        else if (stateKey === "group_info") { workspaceView.panel="info" }
        else if (stateKey === "private_chat") { localData.selectSession("dm_100002") }
        else if (stateKey === "chat_main") {
            mockBackend.applyPreviewPreset("normal");
            workspaceView.openLeftTab("users");
        } else if (stateKey === "join_view") {
            mockBackend.applyPreviewPreset("join");
        } else if (stateKey === "sidebar_roles") {
            mockBackend.applyPreviewPreset("normal");
            workspaceView.openLeftTab("roles");
            if (mockBackend.roles.length > 0)
                workspaceView.activateRoleInComposer(mockBackend.roles[0]);
        } else if (stateKey === "role_manager") {
            mockBackend.applyPreviewPreset("normal");
            roleDialog.openForRole("role_cr");
        } else if (stateKey === "disconnected_thinking") {
            mockBackend.applyPreviewPreset("disconnected");
        } else if (stateKey === "ai_thinking") {
            mockBackend.applyPreviewPreset("thinking");
        } else if (stateKey === "empty_room") {
            mockBackend.applyPreviewPreset("empty");
        } else if (stateKey === "dark_settings") {
            Theme.darkMode = true;
            mockBackend.applyPreviewPreset("normal");
            settingsDialog.open();
        } else if (stateKey === "dark_chat") {
            Theme.darkMode = true;
            mockBackend.applyPreviewPreset("normal");
            workspaceView.openLeftTab("roles");
        } else if (stateKey === "mention_popup") {
            mockBackend.applyPreviewPreset("normal");
            workspaceView.openLeftTab("users");
            workspaceView.openMentionPreview();
        }
    }

    Component.onCompleted: {
        framelessHelper.attach(window);
    }

    // 全局桌面快捷键
    Shortcut {
        sequence: "Ctrl+,"
        onActivated: settingsDialog.opened ? settingsDialog.close() : settingsDialog.open()
    }
    Shortcut {
        enabled: demoMode
        sequence: "Ctrl+Shift+R"
        onActivated: roleDialog.opened ? roleDialog.close() : roleDialog.openForRole("")
    }

    background: Rectangle {
        color: Theme.windowBase
        border.width: window.visibility === Window.Maximized ? 0 : 1
        border.color: Theme.windowBorder
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: window.visibility === Window.Maximized ? 0 : 1
        spacing: 0

        // 1. 32px 一体化无边框顶栏
        WindowTitleBar {
            Layout.fillWidth: true
            targetWindow: window
            backend: mockBackend
            showPreviewControls: window.showPreviewTools
            onRequestOpenSettings: settingsDialog.open()
            onRequestOpenRoles: roleDialog.openForRole("")
        }

        // 2. 主视图切换（入房页 vs 主聊天工作区）
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            AccountView {
                anchors.fill:parent
                visible: reviewAccount || (!demoMode && !realData.authenticated)
                store:realData
            }
            JoinView {
                id: joinView
                anchors.fill: parent
                store: previewData; visible: !reviewAccount && demoMode && !previewData.authenticated
                backend: mockBackend
                onOpenRolesRequested: roleDialog.openForRole("")
                onOpenSettingsRequested: settingsDialog.open()
            }

            ChatWorkspaceView {
                id: workspaceView
                anchors.fill: parent
                store: localData; visible: localData.authenticated
                backend: mockBackend
                onOpenRoleManagerRequested: function(roleId) {
                    roleDialog.openForRole(roleId);
                }
                onOpenSettingsRequested: settingsDialog.open()
            }
        }
    }

    // 3. 模态配置弹窗
    RoleManagerDialog {
        id: roleDialog
        parent: Overlay.overlay
        backend: mockBackend
        onSelectRoleAndClose: function(roleObj) {
            workspaceView.activateRoleInComposer(roleObj);
        }
    }

    SettingsDialog {
        id: settingsDialog
        onConfigureAI:workspaceView.openConfigs()
        store: localData
        parent: Overlay.overlay
        backend: mockBackend
    }

    // 4. 无边框窗口八方向原生拖拽缩放热区（调用 Qt 6 原生 startSystemResize）
    Item {
        anchors.fill: parent
        visible: window.visibility !== Window.Maximized
        z: 999

        readonly property int edgeSize: 5

        // Left
        MouseArea {
            anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
            anchors.topMargin: parent.edgeSize; anchors.bottomMargin: parent.edgeSize
            width: parent.edgeSize; hoverEnabled: true; cursorShape: Qt.SizeHorCursor
            onPressed: window.startSystemResize(Qt.LeftEdge)
        }
        // Right
        MouseArea {
            anchors.right: parent.right; anchors.top: parent.top; anchors.bottom: parent.bottom
            anchors.topMargin: parent.edgeSize; anchors.bottomMargin: parent.edgeSize
            width: parent.edgeSize; hoverEnabled: true; cursorShape: Qt.SizeHorCursor
            onPressed: window.startSystemResize(Qt.RightEdge)
        }
        // Top
        MouseArea {
            anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right
            anchors.leftMargin: parent.edgeSize; anchors.rightMargin: parent.edgeSize
            height: parent.edgeSize; hoverEnabled: true; cursorShape: Qt.SizeVerCursor
            onPressed: window.startSystemResize(Qt.TopEdge)
        }
        // Bottom
        MouseArea {
            anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right
            anchors.leftMargin: parent.edgeSize; anchors.rightMargin: parent.edgeSize
            height: parent.edgeSize; hoverEnabled: true; cursorShape: Qt.SizeVerCursor
            onPressed: window.startSystemResize(Qt.BottomEdge)
        }
        // Top-Left
        MouseArea {
            anchors.top: parent.top; anchors.left: parent.left
            width: parent.edgeSize * 2; height: parent.edgeSize * 2
            hoverEnabled: true; cursorShape: Qt.SizeFDiagCursor
            onPressed: window.startSystemResize(Qt.TopEdge | Qt.LeftEdge)
        }
        // Top-Right
        MouseArea {
            anchors.top: parent.top; anchors.right: parent.right
            width: parent.edgeSize * 2; height: parent.edgeSize * 2
            hoverEnabled: true; cursorShape: Qt.SizeBDiagCursor
            onPressed: window.startSystemResize(Qt.TopEdge | Qt.RightEdge)
        }
        // Bottom-Left
        MouseArea {
            anchors.bottom: parent.bottom; anchors.left: parent.left
            width: parent.edgeSize * 2; height: parent.edgeSize * 2
            hoverEnabled: true; cursorShape: Qt.SizeBDiagCursor
            onPressed: window.startSystemResize(Qt.BottomEdge | Qt.LeftEdge)
        }
        // Bottom-Right
        MouseArea {
            anchors.bottom: parent.bottom; anchors.right: parent.right
            width: parent.edgeSize * 2; height: parent.edgeSize * 2
            hoverEnabled: true; cursorShape: Qt.SizeFDiagCursor
            onPressed: window.startSystemResize(Qt.BottomEdge | Qt.RightEdge)
        }
    }
}



