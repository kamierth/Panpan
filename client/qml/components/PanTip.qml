import QtQuick
import QtQuick.Controls
import "../theme"

ToolTip {
    id: tip
    delay: 400
    margins: 7
    horizontalPadding: 10
    verticalPadding: 6
    contentItem: Text {
        text: tip.text
        textFormat: Text.PlainText
        font.family: Theme.fontUI
        font.pixelSize: Theme.textSm
        color: Theme.textPrimary
    }
    background: Rectangle {
        radius: 7
        color: Theme.cardSurface
        border.color: Theme.borderHairline
    }
}
