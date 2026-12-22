import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"
import "../components"

// 账号登录 / 注册视图 —— 明亮浅蓝白柔和卡片、无渐变大海报、支持默认头像资源选择与纯数字个人号码分配
Rectangle {
    id: root
    color: Theme.windowBase

    required property var backend
    required property var store

    signal openRolesRequested()
    signal openSettingsRequested()

    property string authMode: "login" // "login" | "register"
    property string localError: ""
    property int selectedAvatarIndex: 0
    property bool showLoginPassword: false
    property bool showRegPassword: false

    readonly property var matchedLoginUser: {
        if (!root.store)
            return null;
        var uid = loginIdField.text.trim();
        return uid.length > 0 ? root.store.getUserById(uid) : null;
    }

    function switchMode(mode) {
        root.authMode = mode;
        root.localError = "";
        if (mode === "login")
            Qt.callLater(function() { loginIdField.forceActiveFocus(); });
        else
            Qt.callLater(function() { regNameField.forceActiveFocus(); });
    }

    function submitLogin() {
        root.localError = "";
        var res = root.store.loginWithAccount(loginIdField.text, loginPwdField.text);
        if (!res.ok) {
            root.localError = res.error;
        }
    }

    function submitRegister() {
        root.localError = "";
        var n = regNameField.text.trim();
        var p1 = regPwdField.text;
        var p2 = regConfirmField.text;
        if (n.length === 0 || n.length > 24) {
            root.localError = "请输入 1–24 个字符的昵称";
            regNameField.forceActiveFocus();
            return;
        }
        if (p1.length < 6) {
            root.localError = "请设置至少 6 位登录密码";
            regPwdField.forceActiveFocus();
            return;
        }
        if (p1 !== p2) {
            root.localError = "两次输入的密码不一致";
            regConfirmField.forceActiveFocus();
            return;
        }
        var avatarUrl = Theme.defaultUserAvatars[root.selectedAvatarIndex];
        var res = root.store.registerAccount(n, p1, avatarUrl, regBioField.text);
        if (!res.ok) {
            root.localError = res.error;
        } else {
            regNameField.text = "";
            regPwdField.text = "";
            regConfirmField.text = "";
            regBioField.text = "";
        }
    }

    onVisibleChanged: {
        if (visible) {
            root.localError = "";
            Qt.callLater(function() {
                if (root.authMode === "login")
                    loginIdField.forceActiveFocus();
                else
                    regNameField.forceActiveFocus();
            });
        }
    }

    Rectangle {
        id: card
        width: 428
        height: Math.min(parent.height - 28, cardFlick.contentHeight + 44)
        anchors.centerIn: parent
        radius: Theme.radiusLg
        color: Theme.cardSurface
        border.width: 1
        border.color: Theme.borderHairline

        Flickable {
            id: cardFlick
            anchors.fill: parent
            anchors.margins: 22
            contentWidth: width
            contentHeight: formCol.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            ColumnLayout {
                id: formCol
                width: cardFlick.width
                spacing: 14

                // 1. 头部：清爽图标/实时头像预览 + 标题
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    AvatarItem {
                        Layout.preferredWidth: 46
                        Layout.preferredHeight: 46
                        radius: 14
                        maskColor: Theme.cardSurface
                        source: root.authMode === "login"
                                ? (root.matchedLoginUser ? root.matchedLoginUser.avatarUrl : Theme.defaultUserAvatars[0])
                                : Theme.defaultUserAvatars[root.selectedAvatarIndex]
                        fallbackText: root.authMode === "login"
                                      ? (root.matchedLoginUser ? root.matchedLoginUser.name.slice(0, 1) : "R")
                                      : (regNameField.text.trim().length > 0 ? regNameField.text.trim().slice(0, 1) : "新")
                        fallbackColor: Theme.accent
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            text: root.authMode === "login" ? "登录 Panpan" : "注册 Panpan新账号"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 16
                            font.weight: Font.DemiBold
                        }
                        Text {
                            text: root.authMode === "login"
                                  ? (root.matchedLoginUser
                                     ? ("已识别演示账号：" + root.matchedLoginUser.name + "（" + root.matchedLoginUser.userId + "）")
                                     : "使用纯数字个人号码登录私聊与群聊工作区")
                                  : ("自动分配纯数字个人号码 · 预计分配 " + (root.store ? root.store.peekNextUserId() : "100007"))
                            color: root.matchedLoginUser && root.authMode === "login" ? Theme.accent : Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }
                    }
                }

                // 2. 登录 / 注册 分段切换器
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 34
                    radius: Theme.radiusMd
                    color: Theme.segmentedTrack

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 3
                        spacing: 3

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: Theme.radiusSm
                            color: root.authMode === "login" ? Theme.cardSurface : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "账号登录"
                                color: root.authMode === "login" ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: root.authMode === "login" ? Font.DemiBold : Font.Normal
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.switchMode("login")
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: Theme.radiusSm
                            color: root.authMode === "register" ? Theme.cardSurface : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "注册新账号"
                                color: root.authMode === "register" ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: root.authMode === "register" ? Font.DemiBold : Font.Normal
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.switchMode("register")
                            }
                        }
                    }
                }

                // 3A. 登录表单
                ColumnLayout {
                    visible: root.authMode === "login"
                    Layout.fillWidth: true
                    spacing: 12

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 5

                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                text: "个人号码"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: Font.Medium
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                text: "纯数字字符串 · 从 100001 起"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 38
                            radius: Theme.radiusSm
                            color: loginIdField.activeFocus ? Theme.cardSurface : Theme.subtleSurface
                            border.width: 1
                            border.color: loginIdField.activeFocus ? Theme.accent : Theme.borderHairline

                            TextField {
                                id: loginIdField
                                anchors.fill: parent
                                text: root.store ? root.store.currentUserId : "100001"
                                placeholderText: "输入个人号码，例如 100001"
                                placeholderTextColor: Theme.textMuted
                                maximumLength: 10
                                validator: RegularExpressionValidator { regularExpression: /[0-9]*/ }
                                selectByMouse: true
                                color: Theme.textPrimary
                                selectionColor: Theme.textSelection
                                selectedTextColor: Theme.textPrimary
                                font.family: Theme.fontMono
                                font.pixelSize: 13
                                leftPadding: 12
                                rightPadding: 12
                                verticalAlignment: TextInput.AlignVCenter
                                background: Item {}
                                onTextEdited: root.localError = ""
                                onAccepted: loginPwdField.forceActiveFocus()
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 5

                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                text: "登录密码"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: Font.Medium
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                text: "演示账号密码 123456"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 38
                            radius: Theme.radiusSm
                            color: loginPwdField.activeFocus ? Theme.cardSurface : Theme.subtleSurface
                            border.width: 1
                            border.color: loginPwdField.activeFocus ? Theme.accent : Theme.borderHairline

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 8
                                spacing: 6

                                TextField {
                                    id: loginPwdField
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    text: "123456"
                                    placeholderText: "输入登录密码"
                                    placeholderTextColor: Theme.textMuted
                                    echoMode: root.showLoginPassword ? TextInput.Normal : TextInput.Password
                                    selectByMouse: true
                                    color: Theme.textPrimary
                                    selectionColor: Theme.textSelection
                                    selectedTextColor: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 13
                                    leftPadding: 0
                                    rightPadding: 0
                                    verticalAlignment: TextInput.AlignVCenter
                                    background: Item {}
                                    onTextEdited: root.localError = ""
                                    onAccepted: root.submitLogin()
                                }

                                Rectangle {
                                    Layout.preferredWidth: 26
                                    Layout.preferredHeight: 26
                                    radius: Theme.radiusXs
                                    color: eyeLoginHover.hovered ? Theme.hoverSurface : "transparent"
                                    LucideIcon {
                                        anchors.centerIn: parent
                                        width: 14; height: 14
                                        name: root.showLoginPassword ? "eyeOff" : "eye"
                                        iconColor: Theme.textSecondary
                                    }
                                    MouseArea {
                                        id: eyeLoginHover
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.showLoginPassword = !root.showLoginPassword
                                    }
                                }
                            }
                        }
                    }

                    // 演示账号快速填入芯片
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: "演示账号快捷填入（单击切换号码，双击直接登录）"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }

                        Flow {
                            Layout.fillWidth: true
                            spacing: 6

                            Repeater {
                                model: root.store ? root.store.demoLoginAccounts() : []
                                delegate: Rectangle {
                                    readonly property bool isSel: loginIdField.text.trim() === modelData.userId
                                    height: 28
                                    width: chipRow.implicitWidth + 16
                                    radius: Theme.radiusPill
                                    color: isSel ? Theme.accentSoftBg : (accHover.hovered ? Theme.hoverSurface : Theme.subtleSurface)
                                    border.width: 1
                                    border.color: isSel ? Theme.accentSoftBdr : Theme.borderHairline

                                    RowLayout {
                                        id: chipRow
                                        anchors.centerIn: parent
                                        spacing: 6

                                        AvatarItem {
                                            Layout.preferredWidth: 18
                                            Layout.preferredHeight: 18
                                            circle: true
                                            borderWidth: 0
                                            maskColor: isSel ? Theme.accentSoftBg : (accHover.hovered ? Theme.hoverSurface : Theme.subtleSurface)
                                            source: modelData.avatarUrl
                                            fallbackText: modelData.name.slice(0, 1)
                                        }

                                        Text {
                                            text: modelData.name + " " + modelData.userId
                                            color: isSel ? Theme.accent : Theme.textSecondary
                                            font.family: Theme.fontUI
                                            font.pixelSize: 11
                                            font.weight: isSel ? Font.Medium : Font.Normal
                                        }
                                    }

                                    MouseArea {
                                        id: accHover
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            loginIdField.text = modelData.userId;
                                            loginPwdField.text = "123456";
                                            root.localError = "";
                                        }
                                        onDoubleClicked: {
                                            loginIdField.text = modelData.userId;
                                            loginPwdField.text = "123456";
                                            root.submitLogin();
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 3B. 注册表单（含内置默认头像选择）
                ColumnLayout {
                    visible: root.authMode === "register"
                    Layout.fillWidth: true
                    spacing: 11

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                text: "选择默认头像"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: Font.Medium
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                text: "也可登录后在「我的」随时更换"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Repeater {
                                model: Theme.defaultUserAvatars
                                delegate: Rectangle {
                                    readonly property bool chosen: index === root.selectedAvatarIndex
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 52
                                    radius: Theme.radiusMd
                                    color: chosen ? Theme.accentSoftBg : (avPickHover.hovered ? Theme.hoverSurface : Theme.subtleSurface)
                                    border.width: chosen ? 2 : 1
                                    border.color: chosen ? Theme.accent : Theme.borderHairline

                                    AvatarItem {
                                        anchors.centerIn: parent
                                        width: 38
                                        height: 38
                                        radius: 12
                                        maskColor: chosen ? Theme.accentSoftBg : (avPickHover.hovered ? Theme.hoverSurface : Theme.subtleSurface)
                                        source: modelData
                                        fallbackText: String(index + 1)
                                    }

                                    MouseArea {
                                        id: avPickHover
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.selectedAvatarIndex = index
                                    }
                                }
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                text: "昵称"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: Font.Medium
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                text: "1–24 字符"
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 36
                            radius: Theme.radiusSm
                            color: regNameField.activeFocus ? Theme.cardSurface : Theme.subtleSurface
                            border.width: 1
                            border.color: regNameField.activeFocus ? Theme.accent : Theme.borderHairline

                            TextField {
                                id: regNameField
                                anchors.fill: parent
                                placeholderText: "输入你的显示昵称"
                                placeholderTextColor: Theme.textMuted
                                maximumLength: 24
                                selectByMouse: true
                                color: Theme.textPrimary
                                selectionColor: Theme.textSelection
                                selectedTextColor: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 13
                                leftPadding: 11
                                rightPadding: 11
                                verticalAlignment: TextInput.AlignVCenter
                                background: Item {}
                                onTextEdited: root.localError = ""
                                onAccepted: regPwdField.forceActiveFocus()
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            Text {
                                text: "设置密码"
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: Font.Medium
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 36
                                radius: Theme.radiusSm
                                color: regPwdField.activeFocus ? Theme.cardSurface : Theme.subtleSurface
                                border.width: 1
                                border.color: regPwdField.activeFocus ? Theme.accent : Theme.borderHairline

                                TextField {
                                    id: regPwdField
                                    anchors.fill: parent
                                    placeholderText: "至少 6 位"
                                    placeholderTextColor: Theme.textMuted
                                    echoMode: root.showRegPassword ? TextInput.Normal : TextInput.Password
                                    maximumLength: 32
                                    selectByMouse: true
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 13
                                    leftPadding: 11
                                    rightPadding: 11
                                    verticalAlignment: TextInput.AlignVCenter
                                    background: Item {}
                                    onTextEdited: root.localError = ""
                                    onAccepted: regConfirmField.forceActiveFocus()
                                }
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            RowLayout {
                                Layout.fillWidth: true
                                Text {
                                    text: "确认密码"
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                    font.weight: Font.Medium
                                }
                                Item { Layout.fillWidth: true }
                                Text {
                                    text: root.showRegPassword ? "隐藏" : "显示"
                                    color: Theme.accent
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.showRegPassword = !root.showRegPassword
                                    }
                                }
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 36
                                radius: Theme.radiusSm
                                color: regConfirmField.activeFocus ? Theme.cardSurface : Theme.subtleSurface
                                border.width: 1
                                border.color: regConfirmField.activeFocus ? Theme.accent : Theme.borderHairline

                                TextField {
                                    id: regConfirmField
                                    anchors.fill: parent
                                    placeholderText: "再次输入密码"
                                    placeholderTextColor: Theme.textMuted
                                    echoMode: root.showRegPassword ? TextInput.Normal : TextInput.Password
                                    maximumLength: 32
                                    selectByMouse: true
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 13
                                    leftPadding: 11
                                    rightPadding: 11
                                    verticalAlignment: TextInput.AlignVCenter
                                    background: Item {}
                                    onTextEdited: root.localError = ""
                                    onAccepted: root.submitRegister()
                                }
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        Text {
                            text: "个人简介（选填）"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            radius: Theme.radiusSm
                            color: regBioField.activeFocus ? Theme.cardSurface : Theme.subtleSurface
                            border.width: 1
                            border.color: regBioField.activeFocus ? Theme.accent : Theme.borderHairline

                            TextField {
                                id: regBioField
                                anchors.fill: parent
                                placeholderText: "例如：软件工程课程组 · 客户端开发"
                                placeholderTextColor: Theme.textMuted
                                maximumLength: 40
                                selectByMouse: true
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                leftPadding: 11
                                rightPadding: 11
                                verticalAlignment: TextInput.AlignVCenter
                                background: Item {}
                                onAccepted: root.submitRegister()
                            }
                        }
                    }
                }

                // 4. 错误提示条
                Rectangle {
                    visible: root.localError.length > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: 32
                    radius: Theme.radiusSm
                    color: Theme.statusDangerBg
                    border.width: 1
                    border.color: Theme.statusDangerBdr

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 6
                        LucideIcon { width: 13; height: 13; name: "alert"; iconColor: Theme.statusDanger }
                        Text {
                            Layout.fillWidth: true
                            text: root.localError
                            color: Theme.statusDanger
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }
                    }
                }

                // 5. 主提交按钮
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 38
                    radius: Theme.radiusMd
                    color: submitArea.pressed ? Theme.accentPressed : (submitArea.hovered ? Theme.accentHover : Theme.accent)

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 6
                        Text {
                            text: root.authMode === "login" ? "登录进入会话" : "完成注册并登录"
                            color: Theme.accentText
                            font.family: Theme.fontUI
                            font.pixelSize: 13
                            font.weight: Font.Medium
                        }
                        LucideIcon {
                            width: 13; height: 13
                            name: "arrowRight"
                            iconColor: Theme.accentText
                        }
                    }

                    MouseArea {
                        id: submitArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.authMode === "login" ? root.submitLogin() : root.submitRegister()
                    }
                }

                // 6. 底部真实状态说明与本地工具入口（不声称已真实连接服务端）
                Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Rectangle {
                        width: 6; height: 6; radius: 3
                        color: Theme.accent
                    }
                    Text {
                        Layout.fillWidth: true
                        text: "本地模拟演示 · 待绑定后端鉴权接口"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }

                    Rectangle {
                        height: 24
                        width: preRoleLbl.implicitWidth + 14
                        radius: Theme.radiusSm
                        color: preRoleHover.hovered ? Theme.hoverSurface : "transparent"
                        Text {
                            id: preRoleLbl
                            anchors.centerIn: parent
                            text: "AI 角色 (" + (root.backend && root.backend.roles ? root.backend.roles.length : 0) + ")"
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
                        MouseArea {
                            id: preRoleHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.openRolesRequested()
                        }
                    }

                    Rectangle {
                        width: 26; height: 24
                        radius: Theme.radiusSm
                        color: preSetHover.hovered ? Theme.hoverSurface : "transparent"
                        LucideIcon {
                            anchors.centerIn: parent
                            width: 14; height: 14
                            name: "settings"
                            iconColor: Theme.textSecondary
                        }
                        MouseArea {
                            id: preSetHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.openSettingsRequested()
                        }
                    }
                }
            }
        }
    }
}
