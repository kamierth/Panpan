import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ApplicationWindow {
    id: window
    visible: true
    width: 1080
    height: 720
    minimumWidth: 900
    minimumHeight: 620
    title: "Panpan"
    color: "#F7F4EE"

    readonly property string uiFont: "Microsoft YaHei UI"
    property int selectedRoleIndex: -1
    property string selectedRoleSignature: ""
    property string localJoinError: ""
    property string localChatError: ""

    readonly property var roleOptions: buildRoleOptions()
    readonly property bool aiMode: selectedRoleIndex >= 0 && selectedRoleIndex < (chat.roles ? chat.roles.length : 0)
    readonly property string selectedRoleName: {
        if (!aiMode) return "普通聊天";
        var role = chat.roles[selectedRoleIndex];
        if (!role || role.name === undefined || role.name === null || String(role.name).length === 0)
            return "AI 角色";
        return String(role.name);
    }
    readonly property string joinErrorMessage: localJoinError.length > 0
                                                ? localJoinError
                                                : (chat.error ? String(chat.error) : "")
    readonly property string chatErrorMessage: localChatError.length > 0
                                                ? localChatError
                                                : (chat.error ? String(chat.error) : "")

    function buildRoleOptions() {
        var options = [{
            index: -1,
            name: "普通聊天",
            detail: "发送给房间里的所有人",
            ai: false,
            available: true
        }];
        var list = chat.roles ? chat.roles : [];
        for (var i = 0; i < list.length; ++i) {
            var role = list[i] || {};
            var roleName = role.name !== undefined && role.name !== null && String(role.name).length > 0
                    ? String(role.name) : "AI 角色";
            options.push({
                index: i,
                name: roleName,
                detail: chat.aiReady ? "向 AI 提问，全员可见" : "AI 未就绪",
                ai: true,
                available: !!chat.aiReady
            });
        }
        return options;
    }

    function roleSignature(role) {
        if (!role) return "";
        var n = role.name !== undefined && role.name !== null ? String(role.name) : "";
        var p = role.prompt !== undefined && role.prompt !== null ? String(role.prompt) : "";
        return n + "\u0001" + p;
    }

    function selectRole(index) {
        var count = chat.roles ? chat.roles.length : 0;
        if (index < 0 || index >= count) {
            selectedRoleIndex = -1;
            selectedRoleSignature = "";
            return;
        }
        var role = chat.roles[index];
        selectedRoleIndex = index;
        selectedRoleSignature = roleSignature(role);
        localChatError = "";
    }

    function syncSelectedRole() {
        if (selectedRoleIndex < 0) return;
        var count = chat.roles ? chat.roles.length : 0;
        if (selectedRoleIndex >= count) {
            selectedRoleIndex = -1;
            selectedRoleSignature = "";
            return;
        }
        if (roleSignature(chat.roles[selectedRoleIndex]) !== selectedRoleSignature) {
            selectedRoleIndex = -1;
            selectedRoleSignature = "";
        }
    }

    function avatarColorFor(name) {
        var palette = ["#2F7D6D", "#4B8A9A", "#6D8B57", "#A36E4F", "#726FA8", "#3F8C7C", "#9A6B86", "#5C7F8C"];
        var s = name !== undefined && name !== null ? String(name) : "";
        var hash = 0;
        for (var i = 0; i < s.length; ++i)
            hash = (hash * 31 + s.charCodeAt(i)) % 1000003;
        return palette[hash % palette.length];
    }

    function attemptJoin() {
        if (chat.busy) return;
        localJoinError = "";
        if (chat.error && chat.error.length > 0) chat.clearError();
        var n = joinNameInput.text.trim();
        var r = joinRoomInput.text.trim();
        if (n.length === 0) {
            localJoinError = "请输入昵称";
            joinNameInput.forceActiveFocus();
            return;
        }
        if (n.length > 24) {
            localJoinError = "昵称长度需为 1-24 个字符";
            joinNameInput.forceActiveFocus();
            return;
        }
        if (r.length === 0) {
            localJoinError = "请输入房间名";
            joinRoomInput.forceActiveFocus();
            return;
        }
        if (r.length > 24) {
            localJoinError = "房间名长度需为 1-24 个字符";
            joinRoomInput.forceActiveFocus();
            return;
        }
        chat.join(n, r);
    }

    function leaveRoom() {
        localChatError = "";
        if (chat.error && chat.error.length > 0) chat.clearError();
        chat.leave();
    }

    function dismissChatError() {
        localChatError = "";
        if (chat.error && chat.error.length > 0) chat.clearError();
    }

    function scrollMessagesToBottom() {
        if (!messageList) return;
        messageList.positionViewAtEnd();
        if (messageList.contentHeight > messageList.height)
            messageList.contentY = Math.max(0, messageList.contentHeight - messageList.height);
    }

    function queueScrollToBottom() {
        Qt.callLater(window.scrollMessagesToBottom);
        scrollSettleTimer.restart();
    }

    function sendMessage() {
        if (!chat.connected || chat.busy) return;
        messageInput.forceActiveFocus();
        var trimmed = messageInput.text.trim();
        if (trimmed.length === 0) return;
        if (trimmed.length > 2000) {
            localChatError = "消息长度不能超过 2000 个字符";
            return;
        }
        var roleCount = chat.roles ? chat.roles.length : 0;
        var roleIndex = selectedRoleIndex < roleCount ? selectedRoleIndex : -1;
        if (roleIndex >= 0 && !chat.aiReady) {
            localChatError = "AI 服务尚未就绪，请先切换到普通聊天";
            return;
        }
        localChatError = "";
        if (chat.error && chat.error.length > 0) chat.clearError();
        var wasFollowingTail = messageList.followTail;
        messageList.followTail = true;
        var accepted = chat.send(trimmed, roleIndex);
        if (accepted) {
            messageInput.text = "";
            messageList.followTail = true;
            queueScrollToBottom();
            messageInput.forceActiveFocus();
        } else {
            messageList.followTail = wasFollowingTail;
            if (!(chat.error && chat.error.length > 0))
                localChatError = "消息发送失败，请稍后重试";
        }
    }

    function openRoleManager() {
        if (chat.error && chat.error.length > 0) chat.clearError();
        roleEditor.openManager(selectedRoleIndex);
    }

    Connections {
        target: chat

        function onConnectedChanged() {
            if (chat.connected) {
                localJoinError = "";
                localChatError = "";
                syncSelectedRole();
                messageList.followTail = true;
                queueScrollToBottom();
                Qt.callLater(function() {
                    window.scrollMessagesToBottom();
                    if (chat.connected) messageInput.forceActiveFocus();
                });
            } else {
                localJoinError = "";
                localChatError = "";
                Qt.callLater(function() {
                    if (!chat.connected) joinNameInput.forceActiveFocus();
                });
            }
        }

        function onAiReadyChanged() {
            if (!chat.aiReady && selectedRoleIndex >= 0) {
                selectedRoleIndex = -1;
                selectedRoleSignature = "";
            }
        }

        function onRolesChanged() {
            syncSelectedRole();
        }
    }

    Timer {
        id: scrollSettleTimer
        interval: 60
        repeat: false
        onTriggered: {
            if (messageList.followTail)
                window.scrollMessagesToBottom();
        }
    }

    Component.onCompleted: {
        if (!chat.connected)
            Qt.callLater(function() { joinNameInput.forceActiveFocus(); });
    }

    // ───────────────────────── 加入页 ─────────────────────────
    Rectangle {
        id: joinView
        anchors.fill: parent
        visible: !chat.connected
        gradient: Gradient {
            GradientStop { position: 0.0; color: "#FAF7F1" }
            GradientStop { position: 0.55; color: "#F6F2EA" }
            GradientStop { position: 1.0; color: "#EFEBE2" }
        }

        Rectangle {
            width: Math.max(420, joinView.width * 0.36)
            height: width
            radius: width / 2
            color: "#DDEFE6"
            opacity: 0.55
            x: -width * 0.32
            y: joinView.height - height * 0.62
        }
        Rectangle {
            width: 300
            height: 300
            radius: 150
            color: "#F1E2CC"
            opacity: 0.5
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.rightMargin: -100
            anchors.topMargin: -120
        }

        Rectangle {
            x: joinCard.x
            y: joinCard.y + 14
            width: joinCard.width
            height: joinCard.height
            radius: 30
            color: "#0E3B36"
            opacity: 0.06
        }

        Rectangle {
            id: joinCard
            width: Math.min(980, joinView.width - 96)
            height: Math.min(590, joinView.height - 92)
            anchors.centerIn: parent
            radius: 28
            color: "#FFFDF9"
            border.width: 1
            border.color: "#E8E1D5"

            RowLayout {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 0

                // 左侧品牌视觉面板
                Rectangle {
                    id: joinBrandPanel
                    Layout.preferredWidth: Math.round((joinCard.width - 24) * 0.43)
                    Layout.fillHeight: true
                    radius: 22
                    clip: true
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "#12574E" }
                        GradientStop { position: 1.0; color: "#0A342F" }
                    }

                    Rectangle {
                        width: 220
                        height: 220
                        radius: 110
                        color: "#2B7669"
                        opacity: 0.35
                        x: joinBrandPanel.width - 130
                        y: 44
                    }
                    Rectangle {
                        width: 150
                        height: 150
                        radius: 75
                        color: "#9FE3CD"
                        opacity: 0.07
                        x: -36
                        y: joinBrandPanel.height - 188
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 30
                        anchors.rightMargin: 30
                        anchors.topMargin: 30
                        anchors.bottomMargin: 28
                        spacing: 0

                        RowLayout {
                            spacing: 12
                            Rectangle {
                                Layout.preferredWidth: 42
                                Layout.preferredHeight: 42
                                radius: 13
                                color: "#9FE3CD"
                                Text {
                                    anchors.centerIn: parent
                                    text: "聊"
                                    color: "#0C433C"
                                    font.family: window.uiFont
                                    font.pixelSize: 20
                                    font.weight: Font.Bold
                                }
                            }
                            ColumnLayout {
                                spacing: 0
                                Text {
                                    text: "Panpan"
                                    color: "#FFFFFF"
                                    font.family: window.uiFont
                                    font.pixelSize: 22
                                    font.weight: Font.Bold
                                }
                                Text {
                                    text: "RELAYCHAT"
                                    color: "#9EDCCB"
                                    font.family: window.uiFont
                                    font.pixelSize: 9
                                    font.letterSpacing: 2.2
                                    font.weight: Font.DemiBold
                                    opacity: 0.85
                                }
                            }
                            Item { Layout.fillWidth: true }
                        }

                        Item { Layout.preferredHeight: 30 }

                        Text {
                            Layout.fillWidth: true
                            text: "让每一句\n都被听见。"
                            color: "#FFFFFF"
                            font.family: window.uiFont
                            font.pixelSize: 30
                            font.weight: Font.Bold
                            lineHeight: 1.18
                            textFormat: Text.PlainText
                        }

                        Item { Layout.preferredHeight: 12 }

                        Text {
                            Layout.fillWidth: true
                            text: "实时、轻量的多人聊天室，\n随时向你的 AI 角色发问。"
                            color: "#BFE5D9"
                            font.family: window.uiFont
                            font.pixelSize: 13
                            lineHeight: 1.45
                            wrapMode: Text.Wrap
                            textFormat: Text.PlainText
                        }

                        Item { Layout.fillHeight: true }

                        Item {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 162

                            Rectangle {
                                x: 0
                                y: 0
                                width: Math.min(parent.width, 214)
                                height: 40
                                radius: 14
                                color: "#1B6358"
                                border.width: 1
                                border.color: "#2B766A"
                                Text {
                                    anchors.fill: parent
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    verticalAlignment: Text.AlignVCenter
                                    text: "晚上好，今天聊点什么？"
                                    color: "#EAF7F2"
                                    font.family: window.uiFont
                                    font.pixelSize: 12
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                }
                            }

                            Rectangle {
                                x: parent.width - width
                                y: 48
                                width: 148
                                height: 38
                                radius: 14
                                color: "#9FE3CD"
                                Text {
                                    anchors.centerIn: parent
                                    text: "来聊聊新项目吧"
                                    color: "#0B3B34"
                                    font.family: window.uiFont
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                    textFormat: Text.PlainText
                                }
                            }

                            Rectangle {
                                x: 0
                                y: 94
                                width: Math.min(parent.width, 236)
                                height: 54
                                radius: 14
                                color: "#F8FCFA"
                                border.width: 1
                                border.color: "#CDEADF"
                                Column {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 3
                                    RowLayout {
                                        spacing: 6
                                        Rectangle {
                                            Layout.preferredWidth: 18
                                            Layout.preferredHeight: 18
                                            radius: 9
                                            color: "#0F4E46"
                                            Text {
                                                anchors.centerIn: parent
                                                text: "AI"
                                                color: "#A5E7D3"
                                                font.family: window.uiFont
                                                font.pixelSize: 8
                                                font.weight: Font.DemiBold
                                            }
                                        }
                                        Text {
                                            text: "AI 角色"
                                            color: "#2D7D6D"
                                            font.family: window.uiFont
                                            font.pixelSize: 10
                                            font.weight: Font.DemiBold
                                            textFormat: Text.PlainText
                                        }
                                    }
                                    Text {
                                        width: parent.width
                                        text: "当然，先说说你的想法。"
                                        color: "#28443E"
                                        font.family: window.uiFont
                                        font.pixelSize: 12
                                        elide: Text.ElideRight
                                        textFormat: Text.PlainText
                                    }
                                }
                            }
                        }
                    }
                }

                // 右侧表单
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    ColumnLayout {
                        id: joinForm
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 44
                        anchors.rightMargin: 44
                        spacing: 0

                        Text {
                            text: "进入聊天室"
                            color: "#163732"
                            font.family: window.uiFont
                            font.pixelSize: 27
                            font.weight: Font.Bold
                        }
                        Item { Layout.preferredHeight: 8 }
                        Text {
                            Layout.fillWidth: true
                            text: "填写昵称和房间名，立即开始聊天。"
                            color: "#7B8781"
                            font.family: window.uiFont
                            font.pixelSize: 13
                            wrapMode: Text.Wrap
                        }

                        Item { Layout.preferredHeight: 24 }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Text {
                                text: "昵称"
                                color: "#27413B"
                                font.family: window.uiFont
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                text: "1-24 个字符"
                                color: "#A0A9A3"
                                font.family: window.uiFont
                                font.pixelSize: 11
                            }
                        }
                        Item { Layout.preferredHeight: 8 }

                        TextField {
                            id: joinNameInput
                            objectName: "nicknameInput"
                            Layout.fillWidth: true
                            Layout.preferredHeight: 48
                            placeholderText: "你的昵称"
                            maximumLength: 24
                            selectByMouse: true
                            readOnly: chat.busy
                            opacity: chat.busy ? 0.72 : 1
                            font.family: window.uiFont
                            font.pixelSize: 15
                            color: "#19342F"
                            placeholderTextColor: "#9BA59F"
                            selectionColor: "#A6DFCD"
                            selectedTextColor: "#0B2F2A"
                            leftPadding: 16
                            rightPadding: 16
                            verticalAlignment: TextInput.AlignVCenter
                            onTextEdited: {
                                window.localJoinError = "";
                                if (chat.error && chat.error.length > 0) chat.clearError();
                            }
                            onAccepted: {
                                if (joinRoomInput.text.trim().length === 0)
                                    joinRoomInput.forceActiveFocus();
                                else
                                    window.attemptJoin();
                            }
                            background: Rectangle {
                                radius: 13
                                color: joinNameInput.activeFocus ? "#FFFFFF" : "#FAF8F3"
                                border.width: joinNameInput.activeFocus ? 1.5 : 1
                                border.color: joinNameInput.activeFocus ? "#2B8A79" : "#E3DDD2"
                                Behavior on border.color { ColorAnimation { duration: 120 } }
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                        }

                        Item { Layout.preferredHeight: 14 }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Text {
                                text: "房间"
                                color: "#27413B"
                                font.family: window.uiFont
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                text: "1-24 个字符"
                                color: "#A0A9A3"
                                font.family: window.uiFont
                                font.pixelSize: 11
                            }
                        }
                        Item { Layout.preferredHeight: 8 }

                        TextField {
                            id: joinRoomInput
                            objectName: "roomInput"
                            Layout.fillWidth: true
                            Layout.preferredHeight: 48
                            placeholderText: "例如：设计小组"
                            maximumLength: 24
                            selectByMouse: true
                            readOnly: chat.busy
                            opacity: chat.busy ? 0.72 : 1
                            font.family: window.uiFont
                            font.pixelSize: 15
                            color: "#19342F"
                            placeholderTextColor: "#9BA59F"
                            selectionColor: "#A6DFCD"
                            selectedTextColor: "#0B2F2A"
                            leftPadding: 16
                            rightPadding: 16
                            verticalAlignment: TextInput.AlignVCenter
                            onTextEdited: {
                                window.localJoinError = "";
                                if (chat.error && chat.error.length > 0) chat.clearError();
                            }
                            onAccepted: window.attemptJoin()
                            background: Rectangle {
                                radius: 13
                                color: joinRoomInput.activeFocus ? "#FFFFFF" : "#FAF8F3"
                                border.width: joinRoomInput.activeFocus ? 1.5 : 1
                                border.color: joinRoomInput.activeFocus ? "#2B8A79" : "#E3DDD2"
                                Behavior on border.color { ColorAnimation { duration: 120 } }
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                        }

                        Rectangle {
                            id: joinErrorBox
                            visible: window.joinErrorMessage.length > 0
                            Layout.fillWidth: true
                            Layout.topMargin: visible ? 12 : 0
                            Layout.preferredHeight: visible ? Math.max(44, joinErrorLabel.implicitHeight + 20) : 0
                            radius: 12
                            color: "#FCEDEA"
                            border.width: 1
                            border.color: "#F1C9C2"
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 8
                                Rectangle {
                                    Layout.preferredWidth: 18
                                    Layout.preferredHeight: 18
                                    radius: 9
                                    color: "#D25D4C"
                                    Text {
                                        anchors.centerIn: parent
                                        text: "!"
                                        color: "#FFFFFF"
                                        font.family: window.uiFont
                                        font.pixelSize: 12
                                        font.weight: Font.Bold
                                    }
                                }
                                Text {
                                    id: joinErrorLabel
                                    Layout.fillWidth: true
                                    text: window.joinErrorMessage
                                    color: "#8C3B31"
                                    font.family: window.uiFont
                                    font.pixelSize: 12
                                    wrapMode: Text.Wrap
                                    textFormat: Text.PlainText
                                }
                            }
                        }

                        Item { Layout.preferredHeight: 16 }

                        Button {
                            id: joinButton
                            objectName: "joinButton"
                            Layout.fillWidth: true
                            Layout.preferredHeight: 50
                            enabled: !chat.busy
                            hoverEnabled: true
                            onClicked: window.attemptJoin()
                            contentItem: Text {
                                text: chat.busy ? "正在连接…" : "进入聊天室"
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                color: joinButton.enabled ? "#FFFFFF" : "#E6F0EC"
                                font.family: window.uiFont
                                font.pixelSize: 15
                                font.weight: Font.DemiBold
                            }
                            background: Rectangle {
                                radius: 14
                                color: !joinButton.enabled ? "#8FB4AB" : (joinButton.down ? "#0A3833" : (joinButton.hovered ? "#15675C" : "#0F4E46"))
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                        }

                        Item { Layout.preferredHeight: 16 }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Rectangle {
                                Layout.preferredWidth: 6
                                Layout.preferredHeight: 6
                                radius: 3
                                color: "#6DBBA6"
                            }
                            Text {
                                Layout.fillWidth: true
                                text: "本地演示 · 无需注册 · 消息仅保存在内存中"
                                color: "#98A19C"
                                font.family: window.uiFont
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                        }
                    }
                }
            }
        }
    }

    // ───────────────────────── 聊天页 ─────────────────────────
    Item {
        id: chatView
        anchors.fill: parent
        visible: chat.connected
        opacity: chat.connected ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // 深青绿侧栏
            Rectangle {
                id: sidebar
                Layout.preferredWidth: 268
                Layout.minimumWidth: 268
                Layout.maximumWidth: 268
                Layout.fillHeight: true
                clip: true
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#11524A" }
                    GradientStop { position: 1.0; color: "#0A322D" }
                }

                Rectangle {
                    width: 220
                    height: 220
                    radius: 110
                    color: "#2A7568"
                    opacity: 0.35
                    x: sidebar.width - 124
                    y: -72
                }
                Rectangle {
                    width: 170
                    height: 170
                    radius: 85
                    color: "#9FE3CD"
                    opacity: 0.06
                    x: -82
                    y: sidebar.height - 152
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 20
                    anchors.rightMargin: 20
                    anchors.topMargin: 22
                    anchors.bottomMargin: 20
                    spacing: 16

                    RowLayout {
                        spacing: 11
                        Rectangle {
                            Layout.preferredWidth: 42
                            Layout.preferredHeight: 42
                            radius: 13
                            color: "#9FE3CD"
                            Text {
                                anchors.centerIn: parent
                                text: "聊"
                                color: "#0C433C"
                                font.family: window.uiFont
                                font.pixelSize: 20
                                font.weight: Font.Bold
                            }
                        }
                        ColumnLayout {
                            spacing: 0
                            Text {
                                text: "Panpan"
                                color: "#FFFFFF"
                                font.family: window.uiFont
                                font.pixelSize: 21
                                font.weight: Font.Bold
                            }
                            Text {
                                text: "RELAYCHAT"
                                color: "#9FDCCB"
                                font.family: window.uiFont
                                font.pixelSize: 9
                                font.letterSpacing: 2
                                font.weight: Font.DemiBold
                                opacity: 0.85
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 100
                        radius: 16
                        color: Qt.rgba(1, 1, 1, 0.07)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.12)
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            anchors.topMargin: 13
                            anchors.bottomMargin: 13
                            spacing: 4
                            Text {
                                text: "当前房间"
                                color: "#9FDCCB"
                                font.family: window.uiFont
                                font.pixelSize: 11
                                font.weight: Font.Medium
                                opacity: 0.9
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 4
                                Text {
                                    text: "#"
                                    color: "#9FE3CD"
                                    font.family: window.uiFont
                                    font.pixelSize: 19
                                    font.weight: Font.Bold
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: chat.room ? String(chat.room) : ""
                                    color: "#FFFFFF"
                                    font.family: window.uiFont
                                    font.pixelSize: 19
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                }
                            }
                            RowLayout {
                                spacing: 6
                                Rectangle {
                                    Layout.preferredWidth: 7
                                    Layout.preferredHeight: 7
                                    radius: 4
                                    color: "#9FE3CD"
                                }
                                Text {
                                    text: "已连接"
                                    color: "#CDEBE2"
                                    font.family: window.uiFont
                                    font.pixelSize: 11
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.topMargin: 2
                        spacing: 8
                        Text {
                            text: "在线成员"
                            color: "#BFE3D9"
                            font.family: window.uiFont
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            font.letterSpacing: 0.5
                        }
                        Rectangle {
                            Layout.preferredHeight: 20
                            Layout.preferredWidth: Math.max(26, usersCountLabel.implicitWidth + 14)
                            radius: 10
                            color: Qt.rgba(1, 1, 1, 0.10)
                            Text {
                                id: usersCountLabel
                                anchors.centerIn: parent
                                text: String(chat.users ? chat.users.length : 0)
                                color: "#DDF3EC"
                                font.family: window.uiFont
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumHeight: 60

                        ListView {
                            id: usersList
                            anchors.fill: parent
                            clip: true
                            spacing: 4
                            model: chat.users
                            boundsBehavior: Flickable.StopAtBounds
                            ScrollBar.vertical: ScrollBar {
                                policy: ScrollBar.AsNeeded
                                contentItem: Rectangle {
                                    implicitWidth: 5
                                    radius: 3
                                    color: "#66FFFFFF"
                                    opacity: parent.active ? 1 : 0.4
                                }
                                background: Item {}
                            }
                            delegate: Rectangle {
                                id: userRow
                                width: usersList.width
                                height: 42
                                radius: 11
                                readonly property bool isSelf: modelData === chat.name
                                readonly property string userName: modelData !== undefined && modelData !== null ? String(modelData) : ""
                                color: isSelf ? Qt.rgba(1, 1, 1, 0.09) : "transparent"
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 10
                                    spacing: 10
                                    Rectangle {
                                        Layout.preferredWidth: 28
                                        Layout.preferredHeight: 28
                                        radius: 14
                                        color: userRow.isSelf ? "#9FE3CD" : window.avatarColorFor(userRow.userName)
                                        Text {
                                            anchors.centerIn: parent
                                            text: userRow.userName.length > 0 ? userRow.userName.slice(0, 1).toUpperCase() : "?"
                                            color: userRow.isSelf ? "#0C433C" : "#FFFFFF"
                                            font.family: window.uiFont
                                            font.pixelSize: 12
                                            font.weight: Font.DemiBold
                                            textFormat: Text.PlainText
                                        }
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: userRow.userName
                                        color: "#ECF8F4"
                                        font.family: window.uiFont
                                        font.pixelSize: 13
                                        font.weight: userRow.isSelf ? Font.DemiBold : Font.Normal
                                        elide: Text.ElideRight
                                        textFormat: Text.PlainText
                                    }
                                    Rectangle {
                                        visible: userRow.isSelf
                                        Layout.preferredWidth: 24
                                        Layout.preferredHeight: 18
                                        radius: 9
                                        color: "#9FE3CD"
                                        Text {
                                            anchors.centerIn: parent
                                            text: "我"
                                            color: "#0C433C"
                                            font.family: window.uiFont
                                            font.pixelSize: 10
                                            font.weight: Font.DemiBold
                                        }
                                    }
                                    Rectangle {
                                        Layout.preferredWidth: 6
                                        Layout.preferredHeight: 6
                                        radius: 3
                                        color: "#7FDDBF"
                                        opacity: 0.85
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: aiCardColumn.implicitHeight + 26
                        radius: 15
                        color: Qt.rgba(1, 1, 1, 0.06)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.10)
                        ColumnLayout {
                            id: aiCardColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14
                            anchors.topMargin: 13
                            spacing: 9
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 9
                                Rectangle {
                                    Layout.preferredWidth: 9
                                    Layout.preferredHeight: 9
                                    radius: 5
                                    color: chat.aiReady ? "#9FE3CD" : "#F0B36C"
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1
                                    Text {
                                        text: "AI 助手"
                                        color: "#DDF3EC"
                                        font.family: window.uiFont
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: chat.aiReady ? "已就绪，可向角色提问" : "未就绪，仅支持普通聊天"
                                        color: "#A9CFC4"
                                        font.family: window.uiFont
                                        font.pixelSize: 11
                                        elide: Text.ElideRight
                                        textFormat: Text.PlainText
                                    }
                                }
                            }
                            Button {
                                id: sidebarRoleButton
                                objectName: "roleEditorButton"
                                Layout.fillWidth: true
                                Layout.preferredHeight: 34
                                hoverEnabled: true
                                enabled: chat.connected
                                onClicked: window.openRoleManager()
                                contentItem: Text {
                                    text: "管理 AI 角色"
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    color: "#D6F1E7"
                                    font.family: window.uiFont
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                }
                                background: Rectangle {
                                    radius: 10
                                    color: sidebarRoleButton.hovered ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(1, 1, 1, 0.06)
                                    border.width: 1
                                    border.color: Qt.rgba(0.62, 0.89, 0.80, 0.28)
                                }
                            }
                        }
                    }

                    Button {
                        id: leaveButton
                        objectName: "leaveButton"
                        Layout.fillWidth: true
                        Layout.preferredHeight: 40
                        hoverEnabled: true
                        onClicked: window.leaveRoom()
                        contentItem: Text {
                            text: "离开房间"
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            color: leaveButton.hovered ? "#FFE4DF" : "#C4DDD6"
                            font.family: window.uiFont
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                        background: Rectangle {
                            radius: 11
                            color: leaveButton.down ? Qt.rgba(1, 1, 1, 0.12)
                                                    : (leaveButton.hovered ? Qt.rgba(0.95, 0.45, 0.38, 0.18) : "transparent")
                            border.width: 1
                            border.color: leaveButton.hovered ? Qt.rgba(1, 0.7, 0.65, 0.35) : Qt.rgba(1, 1, 1, 0.16)
                        }
                    }
                }
            }

            // 右侧聊天主区域
            Item {
                id: chatMain
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                Rectangle {
                    anchors.fill: parent
                    color: "#F7F4EE"
                }
                Rectangle {
                    width: 300
                    height: 300
                    radius: 150
                    color: "#E5F0EA"
                    opacity: 0.5
                    x: chatMain.width - 150
                    y: -150
                }

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0

                    // 顶部栏
                    Rectangle {
                        id: chatHeader
                        Layout.fillWidth: true
                        Layout.preferredHeight: 70
                        color: "transparent"

                        Rectangle {
                            anchors.bottom: parent.bottom
                            width: parent.width
                            height: 1
                            color: "#E8E2D7"
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 24
                            anchors.rightMargin: 24
                            spacing: 12

                            Rectangle {
                                Layout.preferredWidth: 38
                                Layout.preferredHeight: 38
                                radius: 12
                                color: "#E3F2EC"
                                border.width: 1
                                border.color: "#C9E6DB"
                                Text {
                                    anchors.centerIn: parent
                                    text: "#"
                                    color: "#0F4E46"
                                    font.family: window.uiFont
                                    font.pixelSize: 18
                                    font.weight: Font.Bold
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2
                                Text {
                                    Layout.fillWidth: true
                                    text: chat.room ? String(chat.room) : ""
                                    color: "#14332E"
                                    font.family: window.uiFont
                                    font.pixelSize: 19
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: "以 " + (chat.name ? String(chat.name) : "") + " 的身份在线 · "
                                          + String(chat.users ? chat.users.length : 0) + " 人在线"
                                    color: "#7D8983"
                                    font.family: window.uiFont
                                    font.pixelSize: 12
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                }
                            }

                            Rectangle {
                                Layout.preferredHeight: 30
                                Layout.preferredWidth: aiChipRow.implicitWidth + 24
                                radius: 15
                                color: chat.aiReady ? "#E4F3ED" : "#FBF0DF"
                                border.width: 1
                                border.color: chat.aiReady ? "#BFE2D5" : "#F0D6B0"
                                RowLayout {
                                    id: aiChipRow
                                    anchors.centerIn: parent
                                    spacing: 6
                                    Rectangle {
                                        Layout.preferredWidth: 7
                                        Layout.preferredHeight: 7
                                        radius: 4
                                        color: chat.aiReady ? "#2A9A7F" : "#D7923F"
                                    }
                                    Text {
                                        text: chat.aiReady ? "AI 已就绪" : "AI 未就绪"
                                        color: chat.aiReady ? "#1E6A5A" : "#8A5A20"
                                        font.family: window.uiFont
                                        font.pixelSize: 12
                                        font.weight: Font.Medium
                                    }
                                }
                            }
                        }
                    }

                    // 消息区
                    Item {
                        id: messageArea
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumHeight: 160

                        ListView {
                            id: messageList
                            objectName: "messageList"
                            anchors.fill: parent
                            clip: true
                            spacing: 14
                            model: chat.messages
                            boundsBehavior: Flickable.StopAtBounds

                            property bool followTail: true

                            onCountChanged: {
                                if (followTail) window.queueScrollToBottom();
                            }
                            onContentHeightChanged: {
                                if (followTail) window.queueScrollToBottom();
                            }
                            onContentYChanged: {
                                if (height > 0 && contentHeight > height)
                                    followTail = (contentY >= contentHeight - height - 28);
                                else if (contentHeight <= height)
                                    followTail = true;
                            }

                            header: Item {
                                width: messageList.width
                                height: 16
                            }
                            footer: Item {
                                width: messageList.width
                                height: 8
                            }

                            ScrollBar.vertical: ScrollBar {
                                policy: ScrollBar.AsNeeded
                                contentItem: Rectangle {
                                    implicitWidth: 6
                                    radius: 3
                                    color: "#B9C8C1"
                                    opacity: parent.active ? 1 : 0.45
                                }
                                background: Item {}
                            }

                            delegate: Item {
                                id: bubbleItem
                                width: messageList.width
                                height: messageContent.height

                                readonly property bool isAI: model.msgKind === "ai"
                                readonly property bool isQuestion: model.msgKind === "question"
                                readonly property bool isOwnHuman: model.msgKind === "human" && model.msgName === chat.name
                                readonly property bool isOwn: isOwnHuman || (isQuestion && model.msgName === chat.name)
                                readonly property string questionTarget: model.msgRole !== undefined && model.msgRole !== null ? String(model.msgRole) : ""
                                readonly property int maxTextWidth: Math.max(150, Math.min(520, bubbleItem.width * 0.62))
                                readonly property color bubbleBg: isAI ? "#F3FBF8"
                                                                      : (isQuestion ? "#E8F6F0"
                                                                                    : (isOwnHuman ? "#0F4E46" : "#FFFFFF"))
                                readonly property color bubbleBorder: isAI ? "#B9E2D3"
                                                                          : (isQuestion ? "#A6DAC8"
                                                                                        : (isOwnHuman ? "#0F4E46" : "#E8E2D8"))
                                readonly property color bubbleFg: isOwnHuman ? "#FFFFFF" : "#1F3531"
                                readonly property string avatarLabel: isAI ? "AI"
                                                                           : (model.msgName !== undefined && model.msgName !== null && String(model.msgName).length > 0
                                                                              ? String(model.msgName).slice(0, 1).toUpperCase() : "?")
                                readonly property color avatarBg: isOwn ? "#CDEBDD"
                                                                        : (isAI ? "#0F4E46" : window.avatarColorFor(model.msgName))
                                readonly property color avatarFg: isOwn ? "#0C453E" : (isAI ? "#A5E7D3" : "#FFFFFF")

                                // 用于测量文本自然宽度，避免气泡超出最大宽度
                                Text {
                                    id: measureText
                                    x: 0
                                    y: 0
                                    z: -1
                                    opacity: 0
                                    enabled: false
                                    text: model.msgText
                                    textFormat: Text.PlainText
                                    font.family: window.uiFont
                                    font.pixelSize: 14
                                    wrapMode: Text.NoWrap
                                }

                                Rectangle {
                                    visible: !bubbleItem.isOwn
                                    x: 20
                                    y: 0
                                    width: 34
                                    height: 34
                                    radius: 17
                                    color: bubbleItem.avatarBg
                                    Text {
                                        anchors.centerIn: parent
                                        text: bubbleItem.avatarLabel
                                        color: bubbleItem.avatarFg
                                        font.family: window.uiFont
                                        font.pixelSize: bubbleItem.isAI ? 11 : 13
                                        font.weight: Font.DemiBold
                                        textFormat: Text.PlainText
                                    }
                                }

                                Rectangle {
                                    visible: bubbleItem.isOwn
                                    x: bubbleItem.width - 20 - 34
                                    y: 0
                                    width: 34
                                    height: 34
                                    radius: 17
                                    color: bubbleItem.avatarBg
                                    Text {
                                        anchors.centerIn: parent
                                        text: bubbleItem.avatarLabel
                                        color: bubbleItem.avatarFg
                                        font.family: window.uiFont
                                        font.pixelSize: bubbleItem.isAI ? 11 : 13
                                        font.weight: Font.DemiBold
                                        textFormat: Text.PlainText
                                    }
                                }

                                Item {
                                    id: messageContent
                                    x: bubbleItem.isOwn ? (bubbleItem.width - 20 - 34 - 10 - width) : (20 + 34 + 10)
                                    y: 0
                                    width: Math.max(metaRow.width, bubble.width)
                                    height: metaWrap.height + 5 + bubble.height

                                    Item {
                                        id: metaWrap
                                        width: messageContent.width
                                        height: metaRow.height

                                        Row {
                                            id: metaRow
                                            x: bubbleItem.isOwn ? parent.width - width : 0
                                            spacing: 6

                                            Text {
                                                width: Math.min(implicitWidth, 160)
                                                text: model.msgName !== undefined && model.msgName !== null ? String(model.msgName) : ""
                                                color: "#42544F"
                                                font.family: window.uiFont
                                                font.pixelSize: 12
                                                font.weight: Font.DemiBold
                                                elide: Text.ElideRight
                                                textFormat: Text.PlainText
                                            }

                                            Rectangle {
                                                visible: bubbleItem.isAI
                                                width: aiBadgeText.implicitWidth + 12
                                                height: 18
                                                radius: 6
                                                color: "#DDF2EA"
                                                border.width: 1
                                                border.color: "#BFE2D5"
                                                Text {
                                                    id: aiBadgeText
                                                    anchors.centerIn: parent
                                                    text: "AI"
                                                    color: "#1E6A5A"
                                                    font.family: window.uiFont
                                                    font.pixelSize: 10
                                                    font.weight: Font.DemiBold
                                                }
                                            }

                                            Rectangle {
                                                visible: bubbleItem.isQuestion
                                                width: questionBadgeText.implicitWidth + 12
                                                height: 18
                                                radius: 6
                                                color: "#F7E8CF"
                                                border.width: 1
                                                border.color: "#EBD2A8"
                                                Text {
                                                    id: questionBadgeText
                                                    anchors.centerIn: parent
                                                    text: bubbleItem.questionTarget.length > 0
                                                          ? "向 " + bubbleItem.questionTarget + " 提问" : "提问"
                                                    color: "#85561E"
                                                    font.family: window.uiFont
                                                    font.pixelSize: 10
                                                    font.weight: Font.DemiBold
                                                    textFormat: Text.PlainText
                                                }
                                            }

                                            Text {
                                                text: model.msgTime !== undefined && model.msgTime !== null ? String(model.msgTime) : ""
                                                color: "#95A09A"
                                                font.family: window.uiFont
                                                font.pixelSize: 11
                                                textFormat: Text.PlainText
                                            }
                                        }
                                    }

                                    Rectangle {
                                        id: bubble
                                        y: metaWrap.height + 5
                                        x: bubbleItem.isOwn ? messageContent.width - width : 0
                                        width: bubbleEdit.width + 28
                                        height: bubbleEdit.height + 20
                                        radius: 18
                                        color: bubbleItem.bubbleBg
                                        border.width: bubbleItem.isOwnHuman ? 0 : 1
                                        border.color: bubbleItem.bubbleBorder

                                        TextEdit {
                                            id: bubbleEdit
                                            x: 14
                                            y: 10
                                            width: Math.max(18, Math.min(bubbleItem.maxTextWidth, Math.ceil(measureText.implicitWidth) + 2))
                                            height: contentHeight
                                            readOnly: true
                                            text: model.msgText !== undefined && model.msgText !== null ? String(model.msgText) : ""
                                            textFormat: TextEdit.PlainText
                                            wrapMode: TextEdit.Wrap
                                            font.family: window.uiFont
                                            font.pixelSize: 14
                                            color: bubbleItem.bubbleFg
                                            selectionColor: bubbleItem.isOwnHuman ? "#63C6AC" : "#A4DDCC"
                                            selectedTextColor: bubbleItem.isOwnHuman ? "#FFFFFF" : "#0B2F2A"
                                            selectByMouse: true
                                            selectByKeyboard: true
                                            persistentSelection: true
                                            activeFocusOnPress: true
                                            leftPadding: 0
                                            rightPadding: 0
                                            topPadding: 0
                                            bottomPadding: 0
                                        }
                                    }
                                }
                            }
                        }

                        // 空状态
                        Item {
                            anchors.fill: parent
                            visible: messageList.count === 0
                            z: 2
                            Column {
                                anchors.centerIn: parent
                                spacing: 10
                                Rectangle {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 64
                                    height: 64
                                    radius: 20
                                    color: "#E5F2EC"
                                    border.width: 1
                                    border.color: "#CBE6DB"
                                    Text {
                                        anchors.centerIn: parent
                                        text: "聊"
                                        color: "#2B7A6C"
                                        font.family: window.uiFont
                                        font.pixelSize: 26
                                        font.weight: Font.DemiBold
                                    }
                                }
                                Item { width: 1; height: 2 }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: "还没有消息"
                                    color: "#364944"
                                    font.family: window.uiFont
                                    font.pixelSize: 16
                                    font.weight: Font.DemiBold
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: "发一条消息，开启这段对话吧"
                                    color: "#8B9691"
                                    font.family: window.uiFont
                                    font.pixelSize: 13
                                }
                            }
                        }

                        // 错误提示条
                        Rectangle {
                            id: errorToast
                            z: 5
                            visible: window.chatErrorMessage.length > 0
                            anchors.top: parent.top
                            anchors.topMargin: 12
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: Math.min(parent.width - 48, 540)
                            height: Math.max(42, toastText.implicitHeight + 20)
                            radius: 13
                            color: "#FDF0ED"
                            border.width: 1
                            border.color: "#F0C7C0"
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 14
                                anchors.rightMargin: 8
                                spacing: 10
                                Rectangle {
                                    Layout.preferredWidth: 18
                                    Layout.preferredHeight: 18
                                    radius: 9
                                    color: "#D25D4C"
                                    Text {
                                        anchors.centerIn: parent
                                        text: "!"
                                        color: "#FFFFFF"
                                        font.family: window.uiFont
                                        font.pixelSize: 12
                                        font.weight: Font.Bold
                                    }
                                }
                                Text {
                                    id: toastText
                                    Layout.fillWidth: true
                                    text: window.chatErrorMessage
                                    color: "#863A30"
                                    font.family: window.uiFont
                                    font.pixelSize: 13
                                    wrapMode: Text.Wrap
                                    textFormat: Text.PlainText
                                }
                                Button {
                                    id: toastCloseButton
                                    Layout.preferredWidth: 28
                                    Layout.preferredHeight: 28
                                    hoverEnabled: true
                                    onClicked: window.dismissChatError()
                                    contentItem: Text {
                                        text: "×"
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                        color: toastCloseButton.hovered ? "#863A30" : "#A87B75"
                                        font.family: window.uiFont
                                        font.pixelSize: 18
                                    }
                                    background: Rectangle {
                                        radius: 14
                                        color: toastCloseButton.hovered ? "#F3DAD5" : "transparent"
                                    }
                                }
                            }
                        }
                    }

                    // 底部输入区
                    Rectangle {
                        id: composer
                        Layout.fillWidth: true
                        Layout.leftMargin: 20
                        Layout.rightMargin: 20
                        Layout.topMargin: 4
                        Layout.bottomMargin: 18
                        Layout.preferredHeight: composerColumn.implicitHeight + 28
                        radius: 20
                        color: "#FFFFFF"
                        border.width: 1
                        border.color: "#E6E1D7"

                        ColumnLayout {
                            id: composerColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14
                            anchors.topMargin: 12
                            spacing: 10

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Button {
                                    id: roleTrigger
                                    objectName: "rolePicker"
                                    Layout.preferredWidth: 214
                                    Layout.preferredHeight: 36
                                    hoverEnabled: true
                                    onClicked: {
                                        if (rolePicker.opened) rolePicker.close();
                                        else rolePicker.open();
                                    }
                                    contentItem: Item {
                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            spacing: 8
                                            Rectangle {
                                                Layout.preferredWidth: 22
                                                Layout.preferredHeight: 22
                                                radius: 7
                                                color: window.aiMode ? "#0F4E46" : "#EFEAE1"
                                                Text {
                                                    anchors.centerIn: parent
                                                    text: window.aiMode ? "AI" : "聊"
                                                    color: window.aiMode ? "#A5E7D3" : "#5E6C66"
                                                    font.family: window.uiFont
                                                    font.pixelSize: window.aiMode ? 9 : 11
                                                    font.weight: Font.DemiBold
                                                }
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: window.aiMode ? ("向 " + window.selectedRoleName + " 提问") : "普通聊天"
                                                color: window.aiMode ? "#15463E" : "#2F443F"
                                                font.family: window.uiFont
                                                font.pixelSize: 13
                                                font.weight: Font.Medium
                                                elide: Text.ElideRight
                                                textFormat: Text.PlainText
                                            }
                                            Text {
                                                text: rolePicker.opened ? "▴" : "▾"
                                                color: "#7B8A84"
                                                font.family: window.uiFont
                                                font.pixelSize: 11
                                            }
                                        }
                                    }
                                    background: Rectangle {
                                        radius: 11
                                        color: window.aiMode
                                               ? (roleTrigger.hovered ? "#DFF2EB" : "#E8F5EF")
                                               : (roleTrigger.hovered || rolePicker.opened ? "#F1EDE5" : "#F7F4EE")
                                        border.width: 1
                                        border.color: window.aiMode ? "#A9DCCA" : "#E3DED4"
                                        Behavior on color { ColorAnimation { duration: 100 } }
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: window.aiMode
                                    text: "问题和回答会展示给房间内所有人"
                                    color: "#8C9791"
                                    font.family: window.uiFont
                                    font.pixelSize: 11
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                }

                                Text {
                                    text: "Enter 发送 · Shift+Enter 换行"
                                    color: "#9AA49E"
                                    font.family: window.uiFont
                                    font.pixelSize: 11
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 10

                                Rectangle {
                                    id: inputShell
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.min(120, Math.max(48, messageInput.implicitHeight + 4))
                                    radius: 14
                                    color: messageInput.activeFocus ? "#FFFFFF" : "#FAF8F3"
                                    border.width: messageInput.activeFocus ? 1.5 : 1
                                    border.color: messageInput.activeFocus ? "#2B8A79" : "#E4DED4"
                                    Behavior on border.color { ColorAnimation { duration: 120 } }
                                    Behavior on color { ColorAnimation { duration: 120 } }

                                    ScrollView {
                                        id: inputScroll
                                        contentWidth: availableWidth
                                        anchors.fill: parent
                                        anchors.margins: 2
                                        clip: true
                                        background: Rectangle { color: "transparent" }
                                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                                        ScrollBar.vertical: ScrollBar {
                                            policy: ScrollBar.AsNeeded
                                            contentItem: Rectangle {
                                                implicitWidth: 5
                                                radius: 3
                                                color: "#BFCFC8"
                                                opacity: parent.active ? 1 : 0.4
                                            }
                                            background: Item {}
                                        }

                                        TextArea {
                                            id: messageInput
                                            implicitWidth: 120
                                            implicitHeight: Math.max(40, contentHeight + topPadding + bottomPadding)
                                            objectName: "messageInput"
                                            width: Math.max(60, inputScroll.width - 12)
                                            placeholderText: window.aiMode
                                                             ? ("向 " + window.selectedRoleName + " 提问…")
                                                             : "输入消息，和大家聊聊…"
                                            placeholderTextColor: "#9BA59F"
                                            wrapMode: TextEdit.Wrap
                                            textFormat: TextEdit.PlainText
                                            font.family: window.uiFont
                                            font.pixelSize: 14
                                            color: "#1D322D"
                                            selectionColor: "#A6DFCD"
                                            selectedTextColor: "#0B2F2A"
                                            selectByMouse: true
                                            activeFocusOnPress: true
                                            leftPadding: 12
                                            rightPadding: 12
                                            topPadding: 10
                                            bottomPadding: 10
                                            background: Rectangle { color: "transparent" }

                                            onTextChanged: {
                                                if (window.localChatError.length > 0)
                                                    window.localChatError = "";
                                            }

                                            Keys.onPressed: function(event) {
                                                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                                    if (event.modifiers & Qt.ShiftModifier) {
                                                        event.accepted = false;
                                                        return;
                                                    }
                                                    if (messageInput.inputMethodComposing) {
                                                        event.accepted = false;
                                                        return;
                                                    }
                                                    if (event.isAutoRepeat) {
                                                        event.accepted = true;
                                                        return;
                                                    }
                                                    event.accepted = true;
                                                    window.sendMessage();
                                                }
                                            }
                                        }
                                    }
                                }

                                Button {
                                    id: sendButton
                                    objectName: "sendButton"
                                    Layout.preferredWidth: 84
                                    Layout.preferredHeight: 46
                                    Layout.alignment: Qt.AlignBottom
                                    enabled: chat.connected && !chat.busy
                                             && messageInput.text.trim().length > 0
                                             && (!window.aiMode || chat.aiReady)
                                    hoverEnabled: true
                                    onClicked: window.sendMessage()
                                    contentItem: Text {
                                        text: window.aiMode ? "提问" : "发送"
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                        color: sendButton.enabled ? "#FFFFFF" : "#98A59F"
                                        font.family: window.uiFont
                                        font.pixelSize: 14
                                        font.weight: Font.DemiBold
                                    }
                                    background: Rectangle {
                                        radius: 14
                                        color: !sendButton.enabled ? "#E9ECE8"
                                               : (sendButton.down ? "#0A3833"
                                                                  : (sendButton.hovered ? "#15675C" : "#0F4E46"))
                                        Behavior on color { ColorAnimation { duration: 120 } }
                                    }
                                }
                            }
                        }

                        // 聊天模式选择弹层
                        Popup {
                            id: rolePicker
                            parent: roleTrigger
                            x: 0
                            y: -height - 8
                            width: 312
                            height: pickerContent.implicitHeight + 16
                            padding: 8
                            modal: false
                            focus: true
                            closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
                            background: Rectangle {
                                radius: 16
                                color: "#FFFFFF"
                                border.width: 1
                                border.color: "#DED8CD"
                            }
                            contentItem: Column {
                                id: pickerContent
                                spacing: 6
                                Text {
                                    width: pickerContent.width
                                    text: "选择聊天模式"
                                    color: "#7B8882"
                                    font.family: window.uiFont
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    leftPadding: 10
                                    topPadding: 2
                                    bottomPadding: 2
                                    textFormat: Text.PlainText
                                }
                                ListView {
                                    id: roleOptionsList
                                    width: pickerContent.width
                                    height: Math.min(264, window.roleOptions.length * 52
                                                              + Math.max(0, window.roleOptions.length - 1) * 3)
                                    model: window.roleOptions
                                    spacing: 3
                                    clip: true
                                    boundsBehavior: Flickable.StopAtBounds
                                    interactive: contentHeight > height
                                    ScrollBar.vertical: ScrollBar {
                                        policy: ScrollBar.AsNeeded
                                        contentItem: Rectangle {
                                            implicitWidth: 5
                                            radius: 3
                                            color: "#C4D2CC"
                                            opacity: parent.active ? 1 : 0.4
                                        }
                                        background: Item {}
                                    }
                                    delegate: Rectangle {
                                        id: roleOptionRow
                                        width: roleOptionsList.width
                                        height: 52
                                        radius: 11
                                        readonly property bool selected: window.selectedRoleIndex === modelData.index
                                        readonly property bool available: modelData.available
                                        color: selected ? "#E3F3ED"
                                                        : ((rowHover.hovered && available) ? "#F6F3EC" : "transparent")
                                        border.width: selected ? 1 : 0
                                        border.color: "#A8DAC9"
                                        Behavior on color { ColorAnimation { duration: 90 } }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            spacing: 9
                                            Rectangle {
                                                Layout.preferredWidth: 28
                                                Layout.preferredHeight: 28
                                                radius: 9
                                                color: modelData.ai ? "#0F4E46" : "#EFEAE0"
                                                Text {
                                                    anchors.centerIn: parent
                                                    text: modelData.ai ? "AI" : "聊"
                                                    color: modelData.ai ? "#A5E7D3" : "#5E6B66"
                                                    font.family: window.uiFont
                                                    font.pixelSize: modelData.ai ? 9 : 11
                                                    font.weight: Font.DemiBold
                                                }
                                            }
                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 1
                                                Text {
                                                    Layout.fillWidth: true
                                                    text: modelData.name
                                                    color: roleOptionRow.available ? "#173A34" : "#9AA39D"
                                                    font.family: window.uiFont
                                                    font.pixelSize: 13
                                                    font.weight: Font.Medium
                                                    elide: Text.ElideRight
                                                    textFormat: Text.PlainText
                                                }
                                                Text {
                                                    Layout.fillWidth: true
                                                    text: modelData.detail
                                                    color: "#8A948F"
                                                    font.family: window.uiFont
                                                    font.pixelSize: 11
                                                    elide: Text.ElideRight
                                                    textFormat: Text.PlainText
                                                }
                                            }
                                            Text {
                                                visible: roleOptionRow.selected
                                                text: "✓"
                                                color: "#1B7868"
                                                font.family: window.uiFont
                                                font.pixelSize: 14
                                                font.weight: Font.Bold
                                            }
                                        }
                                        MouseArea {
                                            id: rowHover
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            enabled: roleOptionRow.available
                                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                            onClicked: {
                                                window.selectRole(modelData.index);
                                                rolePicker.close();
                                                messageInput.forceActiveFocus();
                                            }
                                        }
                                    }
                                }
                                Rectangle {
                                    width: pickerContent.width
                                    height: 1
                                    color: "#EFEAE1"
                                }
                                Rectangle {
                                    id: manageRoleRow
                                    width: pickerContent.width
                                    height: 40
                                    radius: 10
                                    color: manageHover.hovered ? "#F5F2EB" : "transparent"
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 8
                                        Text {
                                            text: "+"
                                            color: "#1B7868"
                                            font.family: window.uiFont
                                            font.pixelSize: 16
                                            font.weight: Font.DemiBold
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: "管理 AI 角色"
                                            color: "#27413B"
                                            font.family: window.uiFont
                                            font.pixelSize: 13
                                            font.weight: Font.Medium
                                        }
                                        Text {
                                            text: "新增 · 编辑 · 删除"
                                            color: "#98A29C"
                                            font.family: window.uiFont
                                            font.pixelSize: 10
                                        }
                                    }
                                    MouseArea {
                                        id: manageHover
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            rolePicker.close();
                                            window.openRoleManager();
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    RoleEditor {
        id: roleEditor
        parent: Overlay.overlay
    }
}
