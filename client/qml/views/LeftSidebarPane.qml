import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"
import "../components"

// 左侧 224px Fluent 集成层叠面板 —— 直接融于 #EEF0F4 窗口基底，含房间快速切换、成员|AI角色分段控制器与底部状态栏
Item {
    id: root
    implicitWidth: 224

    required property var backend
    property var activeComposerRole: null
    property string activeTab: "users" // "users" | "roles"

    signal selectRoleForComposer(var roleObj)
    signal editRoleRequested(string roleId)
    signal createRoleRequested()
    signal openSettingsRequested()
    signal mentionHumanRequested(string userName)

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 6
        anchors.rightMargin: 6
        anchors.topMargin: 2
        anchors.bottomMargin: 6
        spacing: 10

        // 1. 顶部房间身份卡片（点击可快速切换最近房间，右侧一键退房）
        Rectangle {
            id: roomCard
            Layout.fillWidth: true
            Layout.preferredHeight: 54
            radius: Theme.radiusMd
            color: roomCardHover.hovered || roomMenu.opened ? Theme.hoverSurface : Theme.cardSurface
            border.width: 1
            border.color: Theme.borderHairline

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 11
                anchors.rightMargin: 8
                spacing: 6

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    RowLayout {
                        spacing: 4
                        Text {
                            Layout.fillWidth: true
                            text: "# " + root.backend.currentRoom
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                        }
                        LucideIcon {
                            width: 12; height: 12
                            name: "chevronDown"
                            iconColor: Theme.textMuted
                        }
                    }

                    RowLayout {
                        spacing: 5
                        Rectangle {
                            width: 6; height: 6; radius: 3
                            color: root.backend.connectionState === "connected"
                                   ? Theme.statusOnline
                                   : Theme.statusWarn
                        }
                        Text {
                            Layout.fillWidth: true
                            text: (root.backend.connectionState === "connected" ? "已连接 · " :
                                  (root.backend.connectionState === "connecting" ? "连接中 · " : "已断开 · "))
                                  + root.backend.userName
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                        }
                    }
                }

                // 离开当前房间按钮
                Rectangle {
                    z: 2
                    Layout.preferredWidth: 28
                    Layout.preferredHeight: 28
                    radius: Theme.radiusSm
                    color: leaveHover.hovered ? Theme.activeSurface : "transparent"

                    LucideIcon {
                        anchors.centerIn: parent
                        width: 14; height: 14
                        name: "logout"
                        iconColor: leaveHover.hovered ? Theme.statusDanger : Theme.textSecondary
                    }

                    MouseArea {
                        id: leaveHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.backend.leaveRoom()
                    }
                }
            }

            MouseArea {
                id: roomCardHover
                anchors.fill: parent
                anchors.rightMargin: 36
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: roomMenu.opened ? roomMenu.close() : roomMenu.open()
            }

            // 快速切换最近房间下拉菜单
            Popup {
                id: roomMenu
                x: 0
                y: roomCard.height + 4
                width: roomCard.width
                padding: 4
                closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent

                background: Rectangle {
                    radius: Theme.radiusMd
                    color: Theme.cardSurface
                    border.width: 1
                    border.color: Theme.borderHairline
                }

                contentItem: ColumnLayout {
                    spacing: 1
                    Text {
                        Layout.leftMargin: 8; Layout.topMargin: 3; Layout.bottomMargin: 3
                        text: "快速切换房间"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }

                    Repeater {
                        model: root.backend.recentRooms
                        delegate: Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 28
                            radius: Theme.radiusSm
                            color: modelData.active ? Theme.accentSoftBg : (rmHover.hovered ? Theme.hoverSurface : "transparent")

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8; anchors.rightMargin: 8
                                Text {
                                    Layout.fillWidth: true
                                    text: "# " + modelData.name
                                    color: modelData.active ? Theme.accent : Theme.textPrimary
                                    font.family: Theme.fontMono
                                    font.pixelSize: 12
                                    font.weight: modelData.active ? Font.DemiBold : Font.Normal
                                    elide: Text.ElideRight
                                }
                                Text {
                                    text: String(modelData.onlineCount)
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                }
                            }

                            MouseArea {
                                id: rmHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    roomMenu.close();
                                    root.backend.joinRoom(root.backend.userName, modelData.name);
                                }
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle; Layout.topMargin: 2; Layout.bottomMargin: 2 }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 28
                        radius: Theme.radiusSm
                        color: newRmHover.hovered ? Theme.hoverSurface : "transparent"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8; anchors.rightMargin: 8
                            spacing: 6
                            LucideIcon { width: 12; height: 12; name: "plus"; iconColor: Theme.textSecondary }
                            Text {
                                Layout.fillWidth: true
                                text: "输入其他房间 / 更换昵称…"
                                color: Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                            }
                        }

                        MouseArea {
                            id: newRmHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                roomMenu.close();
                                root.backend.leaveRoom();
                            }
                        }
                    }
                }
            }
        }

        // 2. 分段切换控制器：成员 (N) | AI 角色 (M)
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 30
            radius: 5
            color: Theme.segmentedTrack

            RowLayout {
                anchors.fill: parent
                anchors.margins: 2
                spacing: 2

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: Theme.radiusSm
                    color: root.activeTab === "users" ? Theme.cardSurface : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: "成员 (" + (root.backend.onlineUsers ? root.backend.onlineUsers.length : 0) + ")"
                        color: root.activeTab === "users" ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.weight: root.activeTab === "users" ? Font.Medium : Font.Normal
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.activeTab = "users"
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: Theme.radiusSm
                    color: root.activeTab === "roles" ? Theme.cardSurface : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: "AI 角色 (" + (root.backend.roles ? root.backend.roles.length : 0) + ")"
                        color: root.activeTab === "roles" ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.weight: root.activeTab === "roles" ? Font.Medium : Font.Normal
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.activeTab = "roles"
                    }
                }
            }
        }

        // 3A. 在线成员列表视图
        ListView {
            id: usersListView
            visible: root.activeTab === "users"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 3
            model: root.backend.onlineUsers
            boundsBehavior: Flickable.StopAtBounds

            delegate: Rectangle {
                width: usersListView.width
                height: 34
                radius: 5
                color: modelData.isSelf
                       ? Theme.cardSurface
                       : (uHover.hovered ? Theme.hoverSurface : "transparent")
                border.width: modelData.isSelf ? 1 : 0
                border.color: Theme.borderHairline

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8

                    Rectangle {
                        Layout.preferredWidth: 24
                        Layout.preferredHeight: 24
                        radius: 5
                        color: modelData.color ? modelData.color : "#4E6E58"
                        Text {
                            anchors.centerIn: parent
                            text: modelData.avatar
                            color: "#FFFFFF"
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: modelData.name
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                        font.weight: modelData.isSelf ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }

                    Text {
                        text: modelData.isSelf ? "当前身份" : (uHover.hovered ? "提及" : "在线")
                        color: (!modelData.isSelf && uHover.hovered) ? Theme.accent : Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }
                }

                MouseArea {
                    id: uHover
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !modelData.isSelf
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: root.mentionHumanRequested(modelData.name)
                }
            }
        }

        // 3B. 本地 AI 角色快捷列表视图（点击选中 @提问，悬停可编辑）
        ColumnLayout {
            visible: root.activeTab === "roles"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 6

            ListView {
                id: rolesListView
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 5
                model: root.backend.roles
                boundsBehavior: Flickable.StopAtBounds

                delegate: Rectangle {
                    readonly property bool isTarget: root.activeComposerRole !== null
                                                     && root.activeComposerRole.id === modelData.id
                    width: rolesListView.width
                    height: 54
                    radius: 5
                    color: isTarget ? Theme.accentSoftBg : Theme.cardSurface
                    border.width: 1
                    border.color: isTarget ? Theme.accent : Theme.borderHairline

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 3

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Rectangle {
                                Layout.preferredWidth: 20
                                Layout.preferredHeight: 20
                                radius: 4
                                color: modelData.color ? modelData.color : "#2B5F82"
                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.avatar
                                    color: "#FFFFFF"
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: "@" + modelData.name
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                            }

                            // 编辑小按钮
                            Rectangle {
                                z: 2
                                Layout.preferredWidth: 22
                                Layout.preferredHeight: 20
                                radius: 3
                                color: editBtnArea.hovered ? Theme.hoverSurface : "transparent"
                                LucideIcon {
                                    anchors.centerIn: parent
                                    width: 12; height: 12
                                    name: "edit"
                                    iconColor: Theme.textSecondary
                                }
                                MouseArea {
                                    id: editBtnArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.editRoleRequested(modelData.id)
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: modelData.prompt
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        anchors.rightMargin: 32
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (parent.isTarget)
                                root.selectRoleForComposer(null);
                            else
                                root.selectRoleForComposer(modelData);
                        }
                    }
                }
            }

            // 角色管理与新建入口
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                radius: 5
                color: newRoleArea.hovered ? Theme.hoverSurface : Theme.cardSurface
                border.width: 1
                border.color: Theme.borderHairline

                RowLayout {
                    anchors.centerIn: parent
                    spacing: 5
                    LucideIcon { width: 13; height: 13; name: "sliders"; iconColor: Theme.textSecondary }
                    Text {
                        text: "管理与新建角色"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }
                }

                MouseArea {
                    id: newRoleArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.createRoleRequested()
                }
            }
        }

        // 4. 底部连接端点与偏好设置入口
        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderHairline }

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 4
            Layout.rightMargin: 2

            Text {
                Layout.fillWidth: true
                text: "127.0.0.1:8090"
                color: Theme.textSecondary
                font.family: Theme.fontMono
                font.pixelSize: 11
                elide: Text.ElideRight
            }

            Rectangle {
                Layout.preferredWidth: 28
                Layout.preferredHeight: 26
                radius: Theme.radiusSm
                color: setArea.hovered ? Theme.hoverSurface : "transparent"

                LucideIcon {
                    anchors.centerIn: parent
                    width: 15; height: 15
                    name: "settings"
                    iconColor: Theme.textSecondary
                }

                MouseArea {
                    id: setArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openSettingsRequested()
                }
            }
        }
    }
}
