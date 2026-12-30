import QtQuick
import QtQuick.Layouts
import "../theme"

// 结构化代码块组件 —— 支持语言标题栏、鼠标自由拖选代码行、一键复制与微状态反馈
Rectangle {
    id: root
    property string language: "Code"
    property string codeText: ""

    signal selectionChanged(string value)
    signal copyCode(string text)

    property bool copiedFlash: false

    implicitHeight: layoutCol.implicitHeight
    radius: 5
    color: Theme.codeSurface
    border.width: 1
    border.color: Theme.borderHairline
    clip: true

    Timer {
        id: flashTimer
        interval: 1500
        repeat: false
        onTriggered: root.copiedFlash = false
    }

    ColumnLayout {
        id: layoutCol
        width: parent.width
        spacing: 0

        // Header Bar
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 25
            color: Theme.codeHeader

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: Theme.borderSubtle
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 8
                spacing: 6

                Text {
                    Layout.fillWidth: true
                    text: root.language.length > 0 ? root.language : "Code"
                    color: Theme.textSecondary
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }

                Rectangle {
                    Layout.preferredHeight: 19
                    Layout.preferredWidth: copyRow.implicitWidth + 12
                    radius: Theme.radiusXs
                    color: copyArea.hovered ? Theme.hoverSurface : "transparent"

                    RowLayout {
                        id: copyRow
                        anchors.centerIn: parent
                        spacing: 4
                        LucideIcon {
                            width: 11
                            height: 11
                            name: root.copiedFlash ? "check" : "copy"
                            iconColor: root.copiedFlash ? Theme.statusOnline : Theme.textSecondary
                        }
                        Text {
                            text: root.copiedFlash ? "已复制" : "复制"
                            color: root.copiedFlash ? Theme.statusOnline : Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
                    }

                    MouseArea {
                        id: copyArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.copyCode(root.codeText);
                            root.copiedFlash = true;
                            flashTimer.restart();
                        }
                    }
                }
            }
        }

        // Selectable Monospace Code Body
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: codeEdit.contentHeight + 14

            TextEdit {
                id: codeEdit
                onSelectedTextChanged:root.selectionChanged(selectedText)
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                anchors.topMargin: 7
                readOnly: true
                text: root.codeText
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.WrapAnywhere
                font.family: Theme.fontMono
                font.pixelSize: 12
                color: Theme.textPrimary
                selectionColor: Theme.textSelection
                selectedTextColor: Theme.textPrimary
                selectByMouse: true
                selectByKeyboard: true
            }
        }
    }
}
