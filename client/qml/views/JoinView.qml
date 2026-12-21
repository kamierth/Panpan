import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"
import "../components"

// 登录 / 加入聊天室界面 —— 摒弃网页落地页海报与几何装饰，采用克制利落的现代桌面连接面板
Rectangle {
    id: root
    color: Theme.windowBase

    required property var backend
    signal openRolesRequested()
    signal openSettingsRequested()

    property string localError: ""

    function submitJoin() {
        root.localError = "";
        var n = nameField.text.trim();
        var r = roomField.text.trim();
        if (n.length === 0 || n.length > 24) {
            root.localError = "请输入 1–24 个字符的昵称";
            nameField.forceActiveFocus();
            return;
        }
        if (r.length === 0 || r.length > 24) {
            root.localError = "请输入 1–24 个字符的房间名称";
            roomField.forceActiveFocus();
            return;
        }
        root.backend.joinRoom(n, r);
    }

    onVisibleChanged: {
        if (visible) {
            Qt.callLater(function() { roomField.forceActiveFocus(); });
        }
    }

    Rectangle {
        id: card
        width: 404
        height: formCol.implicitHeight + 48
        anchors.centerIn: parent
        radius: 7
        color: Theme.cardSurface
        border.width: 1
        border.color: Theme.borderHairline

        ColumnLayout {
            id: formCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 24
            spacing: 16

            // 1. 头部：实时首字头像预览 + 标题
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    Layout.preferredWidth: 38
                    Layout.preferredHeight: 38
                    radius: 6
                    color: "#2B5F82"
                    Text {
                        anchors.centerIn: parent
                        text: nameField.text.trim().length > 0
                              ? nameField.text.trim().slice(0, 1).toUpperCase()
                              : "R"
                        color: "#FFFFFF"
                        font.family: Theme.fontUI
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Text {
                        text: "加入聊天室"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                    }
                    Text {
                        text: "轻聊 RelayChat · 输入房间名即可进入或新建会话"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

            // 2. 昵称输入框
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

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
                        text: "同房间内唯一 · 1–24 字符"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 36
                    radius: 5
                    color: nameField.activeFocus ? Theme.cardSurface : Theme.subtleSurface
                    border.width: 1
                    border.color: nameField.activeFocus ? Theme.borderControl : Theme.borderHairline
                    clip: true

                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: nameField.activeFocus ? 2 : 0
                        color: Theme.accent
                    }

                    TextField {
                        id: nameField
                        anchors.fill: parent
                        text: root.backend.userName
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
                        onAccepted: roomField.forceActiveFocus()
                    }
                }
            }

            // 3. 房间名称输入框
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "房间名称"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: "内存房间 · 不存在自动创建"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 36
                    radius: 5
                    color: roomField.activeFocus ? Theme.cardSurface : Theme.subtleSurface
                    border.width: 1
                    border.color: roomField.activeFocus ? Theme.borderControl : Theme.borderHairline
                    clip: true

                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: roomField.activeFocus ? 2 : 0
                        color: Theme.accent
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 6

                        Text {
                            text: "#"
                            color: Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 13
                        }

                        TextField {
                            id: roomField
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            text: root.backend.currentRoom
                            placeholderText: "例如 cpp-backend"
                            placeholderTextColor: Theme.textMuted
                            maximumLength: 24
                            selectByMouse: true
                            color: Theme.textPrimary
                            selectionColor: Theme.textSelection
                            selectedTextColor: Theme.textPrimary
                            font.family: Theme.fontMono
                            font.pixelSize: 13
                            leftPadding: 0
                            rightPadding: 0
                            verticalAlignment: TextInput.AlignVCenter
                            background: Item {}
                            onTextEdited: root.localError = ""
                            onAccepted: root.submitJoin()
                        }
                    }
                }
            }

            // 4. 最近房间快捷选择（单击填入，双击直接进房）
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                Text {
                    text: "最近房间（单击选择，双击直接进入）"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: root.backend.recentRooms
                        delegate: Rectangle {
                            readonly property bool isMatch: roomField.text.trim() === modelData.name
                            height: 26
                            width: chipText.implicitWidth + 18
                            radius: Theme.radiusSm
                            color: isMatch ? Theme.accentSoftBg : (chipArea.hovered ? Theme.hoverSurface : Theme.subtleSurface)
                            border.width: 1
                            border.color: isMatch ? Theme.accentSoftBdr : Theme.borderHairline

                            Text {
                                id: chipText
                                anchors.centerIn: parent
                                text: "# " + modelData.name
                                color: isMatch ? Theme.accent : Theme.textSecondary
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                            }

                            MouseArea {
                                id: chipArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    roomField.text = modelData.name;
                                    root.localError = "";
                                }
                                onDoubleClicked: {
                                    roomField.text = modelData.name;
                                    root.submitJoin();
                                }
                            }
                        }
                    }
                }
            }

            // 5. 错误提示条
            Rectangle {
                readonly property string errStr: root.localError.length > 0 ? root.localError : root.backend.errorMessage
                visible: errStr.length > 0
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
                        text: parent.parent.errStr
                        color: Theme.statusDanger
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        elide: Text.ElideRight
                    }
                }
            }

            // 6. 主进入按钮
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 36
                radius: 5
                color: joinBtnArea.pressed ? Theme.accentPressed : (joinBtnArea.hovered ? Theme.accentHover : Theme.accent)

                RowLayout {
                    anchors.centerIn: parent
                    spacing: 6
                    Text {
                        text: "进入聊天室"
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
                    id: joinBtnArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.submitJoin()
                }
            }

            // 7. 底部连接端点与入房前角色/设置快捷入口
            Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Rectangle {
                    width: 6; height: 6; radius: 3
                    color: Theme.statusOnline
                }
                Text {
                    Layout.fillWidth: true
                    text: root.backend.serverEndpoint
                    color: Theme.textMuted
                    font.family: Theme.fontMono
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
                        text: "AI 角色 (" + (root.backend.roles ? root.backend.roles.length : 0) + ")"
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
