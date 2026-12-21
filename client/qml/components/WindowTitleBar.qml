import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import "../theme"

// 32px 一体化浅蓝无边框顶栏 —— 已按要求去掉左上角名字右侧的房间名
Rectangle {
    id: root
    height: 32
    color: Theme.windowBase

    required property Window targetWindow
    required property var backend
    property bool showPreviewControls: true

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

        // 圆润天蓝应用图标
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

        // 状态预览快捷切换器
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
                    text: "状态预览"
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
                width: 196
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
                            { key: "normal",       label: "主聊天 · 正常在线" },
                            { key: "thinking",     label: "主聊天 · AI 正在回复" },
                            { key: "empty",        label: "主聊天 · 空聊天室" },
                            { key: "connecting",   label: "异常态 · 网络连接中" },
                            { key: "disconnected", label: "异常态 · 连接已断开" },
                            { key: "error",        label: "异常态 · 错误提示条" },
                            { key: "login",        label: "切换至 · 账号登录/注册" }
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
                                    root.backend.applyPreviewPreset(modelData.key);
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

        // 窗口控制按钮组
        RowLayout {
            spacing: 0

            Rectangle {
                Layout.preferredWidth: 46; Layout.preferredHeight: 32
                color: minArea.hovered ? Theme.hoverSurface : "transparent"
                Rectangle { anchors.centerIn: parent; width: 10; height: 1; color: Theme.textPrimary }
                MouseArea { id: minArea; anchors.fill: parent; hoverEnabled: true; onClicked: root.targetWindow.showMinimized() }
            }

            Rectangle {
                Layout.preferredWidth: 46; Layout.preferredHeight: 32
                color: maxArea.hovered ? Theme.hoverSurface : "transparent"
                Rectangle {
                    anchors.centerIn: parent; width: 9; height: 9; radius: 1.5
                    color: "transparent"; border.width: 1; border.color: Theme.textPrimary
                }
                MouseArea {
                    id: maxArea; anchors.fill: parent; hoverEnabled: true
                    onClicked: root.targetWindow.visibility === Window.Maximized ? root.targetWindow.showNormal() : root.targetWindow.showMaximized()
                }
            }

            Rectangle {
                Layout.preferredWidth: 46; Layout.preferredHeight: 32
                color: closeArea.hovered ? "#E81123" : "transparent"
                LucideIcon {
                    anchors.centerIn: parent; width: 13; height: 13; name: "close"; strokeW: 1.5
                    iconColor: closeArea.hovered ? "#FFFFFF" : Theme.textPrimary
                }
                MouseArea { id: closeArea; anchors.fill: parent; hoverEnabled: true; onClicked: Qt.quit() }
            }
        }
    }
}
