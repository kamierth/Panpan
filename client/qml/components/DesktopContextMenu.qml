import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

// 原生桌面比例消息右键上下文菜单
Popup {
    id: root
    width: 196
    padding: 4
    modal: false
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    property string fullText: ""
    property string selectedText: ""
    property string senderName: ""

    signal copyTextRequested(string content)
    signal quoteMessageRequested(string sender, string content)
    signal askAiAboutMessageRequested(string content)

    function popupAt(parentItem, mx, my, raw, sel, sender) {
        root.parent = parentItem;
        root.fullText = raw || "";
        root.selectedText = sel || "";
        root.senderName = sender || "";
        var maxX = Math.max(0, parentItem.width - root.width - 8);
        var maxY = Math.max(0, parentItem.height - 156);
        root.x = Math.min(Math.max(8, mx), maxX);
        root.y = Math.min(Math.max(8, my), maxY);
        root.open();
    }

    background: Rectangle {
        radius: Theme.radiusMd
        color: Theme.cardSurface
        border.width: 1
        border.color: Theme.borderHairline
    }

    contentItem: ColumnLayout {
        spacing: 1

        // 1. Copy Selection
        Rectangle {
            readonly property bool canCopySel: root.selectedText.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: 28
            radius: Theme.radiusSm
            color: (selArea.hovered && canCopySel) ? Theme.hoverSurface : "transparent"
            opacity: canCopySel ? 1.0 : 0.45

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 9
                anchors.rightMargin: 9
                spacing: 8
                LucideIcon { width: 13; height: 13; name: "copy"; iconColor: Theme.textSecondary }
                Text {
                    Layout.fillWidth: true
                    text: "复制选中文本"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                }
                Text {
                    text: "Ctrl+C"
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                }
            }

            MouseArea {
                id: selArea
                anchors.fill: parent
                hoverEnabled: true
                enabled: parent.canCopySel
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: {
                    root.copyTextRequested(root.selectedText);
                    root.close();
                }
            }
        }

        // 2. Copy Full Message
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 28
            radius: Theme.radiusSm
            color: fullArea.hovered ? Theme.hoverSurface : "transparent"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 9
                anchors.rightMargin: 9
                spacing: 8
                LucideIcon { width: 13; height: 13; name: "copy"; iconColor: Theme.textSecondary }
                Text {
                    Layout.fillWidth: true
                    text: "复制完整消息"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                }
            }

            MouseArea {
                id: fullArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    root.copyTextRequested(root.fullText);
                    root.close();
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            Layout.topMargin: 2
            Layout.bottomMargin: 2
            color: Theme.borderSubtle
        }

        // 3. Quote Reply
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 28
            radius: Theme.radiusSm
            color: quoteArea.hovered ? Theme.hoverSurface : "transparent"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 9
                anchors.rightMargin: 9
                spacing: 8
                LucideIcon { width: 13; height: 13; name: "reply"; iconColor: Theme.textSecondary }
                Text {
                    Layout.fillWidth: true
                    text: "引用此消息"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                }
            }

            MouseArea {
                id: quoteArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    root.quoteMessageRequested(root.senderName, root.fullText);
                    root.close();
                }
            }
        }

        // 4. Ask AI Role with this message
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 28
            radius: Theme.radiusSm
            color: askArea.hovered ? Theme.hoverSurface : "transparent"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 9
                anchors.rightMargin: 9
                spacing: 8
                LucideIcon { width: 13; height: 13; name: "at"; iconColor: Theme.accent }
                Text {
                    Layout.fillWidth: true
                    text: "以此向 AI 角色追问"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                }
            }

            MouseArea {
                id: askArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    root.askAiAboutMessageRequested(root.fullText);
                    root.close();
                }
            }
        }
    }
}
