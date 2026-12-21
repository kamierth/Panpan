import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import "../theme"

// 32px 一体化浅蓝无边框顶栏 —— 左上角仅展示应用标识与名称（已去掉房间名），不宣称已真实连接
Rectangle {
    id: root
    height: 32
    color: Theme.windowBase

    required property Window targetWindow
    required property var backend
    property bool showPreviewControls: true

    signal previewActionSelected(string actionKey)
    signal requestOpenSettings()
    signal requestOpenRoles()

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton
        onPressed: function(mouse) {
            if (mouse.button === Qt.LeftButton)
                root.targetWindow.startSystemMove();
        }
        onDoubleClicked: function(mouse) {
            if (mouse.button === Qt.LeftButton) {
                if (root.targetWindow.visibility === Window.Maximized)
                    root.targetWindow.showNormal();
                else
                    root.targetWindow.showMaximized();
            }
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 12
        spacing: 8

        // 圆润天蓝应用徽标
        Rectangle {
            width: 18
            height: 18
            radius: 6
            color: Theme.accent
            Text {
                anchors.centerIn: parent
                text: "R"
                color: "#FFFFFF"
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.Bold
            }
        }

        Text {
            text: "轻聊 RelayChat"
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: 12
            font.weight: Font.DemiBold
        }

        Item { Layout.fillWidth: true }

        // 演示状态快速预览菜单（方便检视登录注册、私聊、群聊、群资料与异常模拟态）
        Rectangle {
            id: previewBtn
            visible: root.showPreviewControls
            Layout.preferredHeight: 24
            Layout.preferredWidth: previewRow.implicitWidth + 16
            radius: Theme.radiusPill
            color: previewHover.hovered || previewPopup.opened ? Theme.hoverSurface : "transparent"

            RowLayout {
                id: previewRow
                anchors.centerIn: parent
                spacing: 4
                LucideIcon {
                    width: 12; height: 12
                    name: "eye"
                    iconColor: Theme.textSecondary
                }
                Text {
                    text: "演示场景"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }
                LucideIcon {
                    width: 11; height: 11
                    name: "chevronDown"
                    iconColor: Theme.textMuted
                }
            }

            MouseArea {
                id: previewHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: previewPopup.opened ? previewPopup.close() : previewPopup.open()
            }

            Popup {
                id: previewPopup
                x: previewBtn.width - width
                y: previewBtn.height + 4
                width: 214
                padding: 5
                closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent

                background: Rectangle {
                    radius: Theme.radiusMd
                    color: Theme.cardSurface
                    border.width: 1
                    border.color: Theme.borderHairline
                }

                contentItem: ColumnLayout {
                    spacing: 2

                    Repeater {
                        model: [
                            { key: "group_main",   label: "群聊会话 · 架构讨论群" },
                            { key: "group_info",   label: "群聊会话 · 展开群资料与成员" },
                            { key: "private_main", label: "私聊会话 · 1对1消息区" },
                            { key: "lookup_modal", label: "分类查找 · 查号/加群/建群" },
                            { key: "my_profile",   label: "我的资料 · 个人号码与头像" },
                            { key: "thinking",     label: "AI 交互 · 正在生成回复" },
                            { key: "disconnected", label: "异常模拟 · 连接中断提示" },
                            { key: "login",        label: "账号鉴权 · 登录与注册页" }
                        ]
                        delegate: Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 29
                            radius: Theme.radiusSm
                            color: itemHover.hovered ? Theme.hoverSurface : "transparent"

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 10
                                text: modelData.label
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                            }

                            MouseArea {
                                id: itemHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    previewPopup.close();
                                    root.previewActionSelected(modelData.key);
                                }
                            }
                        }
                    }
                }
            }
        }

        // 浅蓝 / 夜间模式快捷切换
        Rectangle {
            visible: root.showPreviewControls
            Layout.preferredWidth: 28
            Layout.preferredHeight: 24
            radius: 12
            color: themeHover.hovered ? Theme.hoverSurface : "transparent"

            LucideIcon {
                anchors.centerIn: parent
                width: 13; height: 13
                name: Theme.darkMode ? "sun" : "moon"
                iconColor: Theme.textSecondary
            }

            MouseArea {
                id: themeHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Theme.darkMode = !Theme.darkMode
            }
        }

        // 窗口控制按钮组（悬停中文主题提示：最小化 / 最大化 / 还原 / 关闭）
        RowLayout {
            spacing: 0

            Rectangle {
                Layout.preferredWidth: 46; Layout.preferredHeight: 32
                color: minArea.containsMouse ? Theme.hoverSurface : "transparent"
                Rectangle { anchors.centerIn: parent; width: 10; height: 1; color: Theme.textPrimary }
                MouseArea { id: minArea; anchors.fill: parent; hoverEnabled: true; onClicked: root.targetWindow.showMinimized() }
                ToolTip.visible: minArea.containsMouse
                ToolTip.text: "最小化"
                ToolTip.delay: 500
            }

            Rectangle {
                Layout.preferredWidth: 46; Layout.preferredHeight: 32
                color: maxArea.containsMouse ? Theme.hoverSurface : "transparent"

                // 最大化：单个方框
                Rectangle {
                    anchors.centerIn: parent; width: 9; height: 9; radius: 1.5
                    visible: root.targetWindow.visibility !== Window.Maximized
                    color: "transparent"; border.width: 1; border.color: Theme.textPrimary
                }
                // 还原：两个错开方框
                Item {
                    anchors.centerIn: parent; width: 10; height: 10
                    visible: root.targetWindow.visibility === Window.Maximized
                    Rectangle {
                        x: 0; y: 1; width: 7; height: 7; radius: 1
                        color: "transparent"; border.width: 1; border.color: Theme.textPrimary
                    }
                    Rectangle {
                        x: 3; y: 0; width: 7; height: 7; radius: 1
                        color: maxArea.containsMouse ? Theme.hoverSurface : Theme.windowBase
                        border.width: 1; border.color: Theme.textPrimary
                    }
                }

                MouseArea {
                    id: maxArea; anchors.fill: parent; hoverEnabled: true
                    onClicked: root.targetWindow.visibility === Window.Maximized ? root.targetWindow.showNormal() : root.targetWindow.showMaximized()
                }
                ToolTip.visible: maxArea.containsMouse
                ToolTip.text: root.targetWindow.visibility === Window.Maximized ? "还原" : "最大化"
                ToolTip.delay: 500
            }

            Rectangle {
                Layout.preferredWidth: 46; Layout.preferredHeight: 32
                color: closeArea.containsMouse ? "#E81123" : "transparent"
                LucideIcon {
                    anchors.centerIn: parent; width: 13; height: 13; name: "close"; strokeW: 1.5
                    iconColor: closeArea.containsMouse ? "#FFFFFF" : Theme.textPrimary
                }
                MouseArea { id: closeArea; anchors.fill: parent; hoverEnabled: true; onClicked: Qt.quit() }
                ToolTip.visible: closeArea.containsMouse
                ToolTip.text: "关闭"
                ToolTip.delay: 500
            }
        }
    }
}
