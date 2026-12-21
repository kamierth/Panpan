import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"
import "../components"

// 主聊天工作区 —— 左侧集成层叠面板 + 右侧内嵌纯白圆角工作画布 (Fluent 2 Content Layer)
Rectangle {
    id: root
    color: Theme.windowBase

    required property var backend

    signal openRoleManagerRequested(string roleId)
    signal openSettingsRequested()

    property bool sidebarCollapsed: false
    readonly property bool effectiveSidebarVisible: !sidebarCollapsed && width >= 700

    function activateRoleInComposer(roleObj) {
        composerBar.setTargetRole(roleObj);
    }

    function openLeftTab(tabName) {
        sidebarCollapsed = false;
        leftPane.activeTab = tabName;
    }

    function openMentionPreview() {
        composerBar.openMentionMenu();
    }

    function scrollToBottom() {
        if (msgListView.count > 0) {
            msgListView.positionViewAtEnd();
            if (msgListView.contentHeight > msgListView.height)
                msgListView.contentY = Math.max(0, msgListView.contentHeight - msgListView.height);
            msgListView.followTail = true;
        }
    }

    DesktopContextMenu {
        id: contextMenu
        onCopyTextRequested: function(content) {
            root.backend.copyToClipboard(content);
        }
        onQuoteMessageRequested: function(sender, content) {
            composerBar.insertQuote(sender, content);
        }
        onAskAiAboutMessageRequested: function(content) {
            composerBar.insertAiFollowup(content);
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: root.effectiveSidebarVisible ? 2 : 6
        anchors.rightMargin: 6
        anchors.bottomMargin: 6
        anchors.topMargin: 0
        spacing: 2

        // 1. 左侧层叠集成面板
        LeftSidebarPane {
            id: leftPane
            visible: root.effectiveSidebarVisible
            Layout.preferredWidth: 226
            Layout.fillHeight: true
            backend: root.backend
            activeComposerRole: composerBar.activeRole

            onSelectRoleForComposer: function(roleObj) {
                composerBar.setTargetRole(roleObj);
            }
            onEditRoleRequested: function(roleId) {
                root.openRoleManagerRequested(roleId);
            }
            onCreateRoleRequested: {
                root.openRoleManagerRequested("");
            }
            onOpenSettingsRequested: {
                root.openSettingsRequested();
            }
            onMentionHumanRequested: function(uName) {
                composerBar.insertTextAndFocus("@" + uName + " ");
            }
        }

        // 2. 右侧内嵌纯白圆角内容画布
        Rectangle {
            id: contentCanvas
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: 7
            color: Theme.contentSurface
            border.width: 1
            border.color: Theme.borderHairline
            clip: true

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                // 2.1 顶部 46px 房间标题与工具栏
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 46
                    color: "transparent"

                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: 1
                        color: Theme.borderSubtle
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        spacing: 8

                        // 折叠/展开侧栏按钮
                        Rectangle {
                            visible: root.width >= 700
                            Layout.preferredWidth: 28
                            Layout.preferredHeight: 28
                            radius: Theme.radiusSm
                            color: toggleSideHover.hovered ? Theme.hoverSurface : "transparent"

                            LucideIcon {
                                anchors.centerIn: parent
                                width: 15; height: 15
                                name: "panelLeft"
                                iconColor: Theme.textSecondary
                            }

                            MouseArea {
                                id: toggleSideHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.sidebarCollapsed = !root.sidebarCollapsed
                            }
                        }

                        Text {
                            text: root.backend.currentRoom
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                            textFormat: Text.PlainText
                        }

                        Text {
                            Layout.fillWidth: true
                            text: "· " + (root.backend.onlineUsers ? root.backend.onlineUsers.length : 0)
                                  + " 人在线 · " + root.backend.roomTopic
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                        }

                        // AI 服务状态静默指示（拒绝花哨彩色大胶囊，仅圆点+克制文本）
                        RowLayout {
                            spacing: 5
                            Rectangle {
                                width: 6; height: 6; radius: 3
                                color: root.backend.aiReady ? Theme.statusOnline : Theme.statusWarn
                            }
                            Text {
                                text: root.backend.aiReady ? "AI 服务可用" : "AI 未配置"
                                color: Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                            }
                        }

                        Rectangle { width: 1; height: 14; color: Theme.borderSubtle; Layout.leftMargin: 4; Layout.rightMargin: 2 }

                        // 角色管理直达按钮
                        Rectangle {
                            Layout.preferredHeight: 28
                            Layout.preferredWidth: roleToolRow.implicitWidth + 16
                            radius: Theme.radiusSm
                            color: roleToolHover.hovered ? Theme.hoverSurface : "transparent"

                            RowLayout {
                                id: roleToolRow
                                anchors.centerIn: parent
                                spacing: 5
                                LucideIcon { width: 14; height: 14; name: "sliders"; iconColor: Theme.textSecondary }
                                Text {
                                    text: "角色管理"
                                    color: Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                }
                            }

                            MouseArea {
                                id: roleToolHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.openRoleManagerRequested("")
                            }
                        }
                    }
                }

                // 2.2 顶部非模态连接状态/错误横幅
                ConnectionBanner {
                    connectionState: root.backend.connectionState
                    errorMessage: root.backend.errorMessage
                    endpoint: root.backend.serverEndpoint
                    onRequestReconnect: root.backend.reconnect()
                    onRequestLeave: root.backend.leaveRoom()
                    onRequestDismissError: root.backend.clearError()
                }

                // 2.3 高性能聊天消息流区域
                Item {
                    id: streamArea
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    ListView {
                        id: msgListView
                        anchors.fill: parent
                        clip: true
                        model: root.backend.messages
                        boundsBehavior: Flickable.StopAtBounds
                        cacheBuffer: 1200

                        property bool followTail: true

                        header: Item { width: msgListView.width; height: 10 }
                        footer: Item { width: msgListView.width; height: 14 }

                        onCountChanged: {
                            if (followTail)
                                Qt.callLater(root.scrollToBottom);
                        }
                        onHeightChanged: {
                            if (followTail)
                                Qt.callLater(root.scrollToBottom);
                        }
                        onContentHeightChanged: {
                            if (followTail)
                                Qt.callLater(root.scrollToBottom);
                        }
                        onMovementEnded: {
                            if (contentHeight > height)
                                followTail = (contentY >= contentHeight - height - 24);
                            else
                                followTail = true;
                        }
                        onFlickEnded: {
                            if (contentHeight > height)
                                followTail = (contentY >= contentHeight - height - 24);
                            else
                                followTail = true;
                        }

                        ScrollBar.vertical: ScrollBar {
                            policy: ScrollBar.AsNeeded
                            contentItem: Rectangle {
                                implicitWidth: 5
                                radius: 2.5
                                color: Theme.borderControl
                                opacity: parent.active ? 0.85 : 0.35
                            }
                            background: Item {}
                        }

                        delegate: MessageDelegate {
                            onCopyRequested: function(txt) {
                                root.backend.copyToClipboard(txt);
                            }
                            onQuoteRequested: function(sender, txt) {
                                composerBar.insertQuote(sender, txt);
                            }
                            onAskAiRequested: function(txt) {
                                composerBar.insertAiFollowup(txt);
                            }
                            onContextMenuRequested: function(sx, sy, raw, sel, sender) {
                                var localPt = contentCanvas.mapFromItem(null, sx, sy);
                                contextMenu.popupAt(contentCanvas, localPt.x, localPt.y, raw, sel, sender);
                            }
                        }
                    }

                    // 空聊天室初始态（简洁克制，无夸张插画与口号）
                    Item {
                        anchors.fill: parent
                        visible: msgListView.count === 0

                        ColumnLayout {
                            anchors.centerIn: parent
                            width: 376
                            spacing: 10

                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter
                                width: 42
                                height: 42
                                radius: 6
                                color: Theme.subtleSurface
                                border.width: 1
                                border.color: Theme.borderHairline

                                LucideIcon {
                                    anchors.centerIn: parent
                                    width: 18; height: 18
                                    name: "hash"
                                    iconColor: Theme.textSecondary
                                }
                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: "# " + root.backend.currentRoom
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                            }

                            Text {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignHCenter
                                text: "当前房间暂无消息记录。\n直接输入文本与房间成员对话，或键入 @ 调用本地 AI 角色。"
                                wrapMode: Text.Wrap
                                lineHeight: 1.45
                                color: Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                            }

                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter
                                Layout.topMargin: 4
                                spacing: 8

                                Rectangle {
                                    height: 28
                                    width: hiLbl.implicitWidth + 20
                                    radius: Theme.radiusSm
                                    color: hiArea.hovered ? Theme.hoverSurface : Theme.subtleSurface
                                    border.width: 1
                                    border.color: Theme.borderHairline
                                    Text {
                                        id: hiLbl
                                        anchors.centerIn: parent
                                        text: "发送问候消息"
                                        color: Theme.textPrimary
                                        font.family: Theme.fontUI
                                        font.pixelSize: 12
                                    }
                                    MouseArea {
                                        id: hiArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.backend.sendMessage("大家好，我已进入房间 #" + root.backend.currentRoom + "。", "")
                                    }
                                }

                                Rectangle {
                                    height: 28
                                    width: askDemoLbl.implicitWidth + 20
                                    radius: Theme.radiusSm
                                    color: askDemoArea.hovered ? Theme.hoverSurface : Theme.subtleSurface
                                    border.width: 1
                                    border.color: Theme.borderHairline
                                    Text {
                                        id: askDemoLbl
                                        anchors.centerIn: parent
                                        text: "@代码审阅 提问"
                                        color: Theme.accent
                                        font.family: Theme.fontUI
                                        font.pixelSize: 12
                                    }
                                    MouseArea {
                                        id: askDemoArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (root.backend.roles && root.backend.roles.length > 0)
                                                composerBar.setTargetRole(root.backend.roles[0]);
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 向上翻阅历史时的“回到底部”轻量悬浮按钮
                    Rectangle {
                        visible: !msgListView.followTail && msgListView.count > 0
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.rightMargin: 18
                        anchors.bottomMargin: 12
                        height: 28
                        width: backBtmLbl.implicitWidth + 20
                        radius: Theme.radiusMd
                        color: Theme.cardSurface
                        border.width: 1
                        border.color: Theme.borderHairline

                        Text {
                            id: backBtmLbl
                            anchors.centerIn: parent
                            text: "↓ 回到底部"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                msgListView.followTail = true;
                                root.scrollToBottom();
                            }
                        }
                    }
                }

                // 2.4 非阻塞式 AI 正在回复状态指示行（普通聊天完全不受阻断）
                Rectangle {
                    visible: root.backend.aiThinking
                    Layout.fillWidth: true
                    Layout.preferredHeight: visible ? 28 : 0
                    color: Theme.subtleSurface
                    clip: true

                    Rectangle {
                        anchors.top: parent.top
                        width: parent.width; height: 1
                        color: Theme.borderSubtle
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 18
                        anchors.rightMargin: 18
                        spacing: 8

                        // 克制的呼吸圆点动画
                        Row {
                            spacing: 3
                            Repeater {
                                model: 3
                                delegate: Rectangle {
                                    width: 4; height: 4; radius: 2
                                    color: Theme.accent
                                    SequentialAnimation on opacity {
                                        loops: Animation.Infinite
                                        running: root.backend.aiThinking
                                        PauseAnimation { duration: index * 160 }
                                        NumberAnimation { from: 0.25; to: 1.0; duration: 360 }
                                        NumberAnimation { from: 1.0; to: 0.25; duration: 360 }
                                    }
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: root.backend.aiThinkingRole + " 正在生成回复…（房间内普通消息收发不受影响）"
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                    }
                }

                // 2.5 Fluent 2 底线强调输入区
                ComposerBar {
                    id: composerBar
                    roles: root.backend.roles
                    connected: root.backend.connectionState === "connected"
                    aiReady: root.backend.aiReady
                    onSendMessageRequested: function(txt, roleId) {
                        msgListView.followTail = true;
                        root.backend.sendMessage(txt, roleId);
                        Qt.callLater(root.scrollToBottom);
                    }
                    onManageRolesRequested: root.openRoleManagerRequested("")
                }
            }
        }
    }

    Component.onCompleted: {
        Qt.callLater(root.scrollToBottom);
    }
}
