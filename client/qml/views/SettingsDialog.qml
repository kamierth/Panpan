import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"
import "../components"

// 桌面客户端偏好设置面板 —— 外观主题（浅色/深色）、消息密度、发送快捷键、@AI 单次自动恢复与会话操作
Popup {
    id: root
    modal: true
    focus: true
    padding: 20
    closePolicy: Popup.CloseOnEscape
    width: 484
    x: parent ? Math.round((parent.width - width) / 2) : 0
    y: parent ? Math.round((parent.height - height) / 2) : 0

    required property var backend
    required property var store
    signal configureAI()

    Overlay.modal: Rectangle {
        color: Theme.darkMode ? "#88090B0E" : "#55181C24"
    }

    background: Rectangle {
        radius: 7
        color: Theme.cardSurface
        border.width: 1
        border.color: Theme.borderHairline
    }

    contentItem: Item {
        implicitWidth: root.width - root.leftPadding - root.rightPadding
        implicitHeight: contentCol.implicitHeight

        ColumnLayout {
            id: contentCol
            width: parent.width
            spacing: 14

        // Header
        RowLayout {
            Layout.fillWidth: true
            Text {
                text: "偏好设置"
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 15
                font.weight: Font.DemiBold
            }
            Item { Layout.fillWidth: true }
            Rectangle {
                width: 28; height: 28; radius: Theme.radiusSm
                color: clsHover.hovered ? Theme.hoverSurface : "transparent"
                LucideIcon { anchors.centerIn: parent; width: 13; height: 13; name: "close"; iconColor: Theme.textSecondary }
                MouseArea {
                    id: clsHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: root.close()
                }
            }
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

        // 1. 外观主题（浅色默认 / 深色模式）
        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Text { text: "外观主题"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 13; font.weight: Font.Medium }
                Text { text: "浅色主题优先调校，支持深色低眩光夜间模式"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 11 }
            }
            Item { Layout.fillWidth: true }

            Rectangle {
                Layout.preferredWidth: 156
                Layout.preferredHeight: 28
                radius: 5
                color: Theme.segmentedTrack

                RowLayout {
                    anchors.fill: parent; anchors.margins: 2; spacing: 2
                    Rectangle {
                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 3
                        color: !Theme.darkMode ? Theme.cardSurface : "transparent"
                        Text { anchors.centerIn: parent; text: "浅色"; color: !Theme.darkMode ? Theme.textPrimary : Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 12 }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Theme.darkMode = false }
                    }
                    Rectangle {
                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 3
                        color: Theme.darkMode ? Theme.cardSurface : "transparent"
                        Text { anchors.centerIn: parent; text: "深色"; color: Theme.darkMode ? Theme.textPrimary : Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 12 }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Theme.darkMode = true }
                    }
                }
            }
        }

        Button {
            visible:!demoMode && root.store.authenticated
            Layout.fillWidth:true
            text:"AI 调用接口设置    ›"
            contentItem:Label {text:parent.text;color:Theme.accent;verticalAlignment:Text.AlignVCenter;leftPadding:12}
            background:Rectangle {radius:8;color:Theme.subtleSurface}
            onClicked:{root.close();root.configureAI()}
        }
        // 2. 消息流紧凑度
        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Text { text: "消息排版密度"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 13; font.weight: Font.Medium }
                Text { text: "调整不同发言簇之间的垂直呼吸间距"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 11 }
            }
            Item { Layout.fillWidth: true }

            Rectangle {
                Layout.preferredWidth: 156
                Layout.preferredHeight: 28
                radius: 5
                color: Theme.segmentedTrack

                RowLayout {
                    anchors.fill: parent; anchors.margins: 2; spacing: 2
                    Rectangle {
                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 3
                        color: !Theme.compactDensity ? Theme.cardSurface : "transparent"
                        Text { anchors.centerIn: parent; text: "标准"; color: !Theme.compactDensity ? Theme.textPrimary : Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 12 }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Theme.compactDensity = false }
                    }
                    Rectangle {
                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 3
                        color: Theme.compactDensity ? Theme.cardSurface : "transparent"
                        Text { anchors.centerIn: parent; text: "紧凑"; color: Theme.compactDensity ? Theme.textPrimary : Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 12 }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Theme.compactDensity = true }
                    }
                }
            }
        }

        // 3. 发送快捷键
        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Text { text: "发送消息快捷键"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 13; font.weight: Font.Medium }
                Text { text: "输入多行文字时可切换为 Ctrl+Enter 发送"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 11 }
            }
            Item { Layout.fillWidth: true }

            Rectangle {
                Layout.preferredWidth: 156
                Layout.preferredHeight: 28
                radius: 5
                color: Theme.segmentedTrack

                RowLayout {
                    anchors.fill: parent; anchors.margins: 2; spacing: 2
                    Rectangle {
                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 3
                        color: !Theme.ctrlEnterToSend ? Theme.cardSurface : "transparent"
                        Text { anchors.centerIn: parent; text: "Enter"; color: !Theme.ctrlEnterToSend ? Theme.textPrimary : Theme.textSecondary; font.family: Theme.fontMono; font.pixelSize: 11 }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Theme.ctrlEnterToSend = false }
                    }
                    Rectangle {
                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 3
                        color: Theme.ctrlEnterToSend ? Theme.cardSurface : "transparent"
                        Text { anchors.centerIn: parent; text: "Ctrl+Enter"; color: Theme.ctrlEnterToSend ? Theme.textPrimary : Theme.textSecondary; font.family: Theme.fontMono; font.pixelSize: 11 }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Theme.ctrlEnterToSend = true }
                    }
                }
            }
        }

        // 4. @角色 单次提问后自动恢复普通聊天
        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Text { text: "@AI 提问后自动恢复普通聊天"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 13; font.weight: Font.Medium }
                Text { text: "防止提问一句后忘记取消角色，将下一句闲聊误发给 AI"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 11 }
            }
            Item { Layout.fillWidth: true }

            Rectangle {
                Layout.preferredWidth: 42
                Layout.preferredHeight: 22
                radius: 11
                color: Theme.autoResetAiTarget ? Theme.accent : Theme.segmentedTrack

                Rectangle {
                    y: 3
                    x: Theme.autoResetAiTarget ? 23 : 3
                    width: 16; height: 16; radius: 8
                    color: "#FFFFFF"
                    Behavior on x { NumberAnimation { duration: 120 } }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Theme.autoResetAiTarget = !Theme.autoResetAiTarget
                }
            }
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }

        // 5. 服务端信息与清屏操作
        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Text { text: "服务端连接地址"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 12 }
                Text { text: demoMode ? "离线" : "ws://127.0.0.1:8090/v2/ws"; color: Theme.textMuted; font.family: Theme.fontMono; font.pixelSize: 11 }
            }
            Item { Layout.fillWidth: true }

            Rectangle {
                visible: !!root.store.activeSession
                height: 28
                width: clrLbl.implicitWidth + 18
                radius: Theme.radiusSm
                color: clrHover.hovered ? Theme.hoverSurface : Theme.subtleSurface
                border.width: 1
                border.color: Theme.borderHairline
                Text {
                    id: clrLbl
                    anchors.centerIn: parent
                    text: "清空当前屏幕消息"
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                }
                MouseArea {
                    id: clrHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.store.clearActiveMessages();
                        root.close();
                    }
                }
            }
        }
        }
    }
}

