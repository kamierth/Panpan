import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

// 消息右键菜单 —— 参考 QQ 简洁风：图标 + 文本、分组分隔线、圆角、主题自适应、防越界。
// 顶层 Popup，parent 固定为 Overlay.overlay，通过 showAt(item, x, y) 接收 item 局部坐标并夹紧到窗口内。
Popup {
    id: root
    parent: Overlay.overlay
    width: 152
    height: (canRetry?32:0)+(canRecall?32:0)+(picture ? 104 : 72) + ((canAsk || canAskImage) ? 41 : 0) + ((canAsk && canAskImage) ? 32 : 0)
    margins: 7
    padding: 5
    modal: false
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    // 当前会话是否允许向 AI 角色追问（决定“询问 AI”项是否显示）
    property bool canAsk: false
    property bool canAskImage: false

    property bool canRetry:false
    signal retryChosen()
    property bool canRecall:false
    signal recallChosen()
    property bool picture:false
    signal viewChosen()
    signal saveChosen()
    signal copyChosen()
    signal quoteChosen()
    signal askChosen()
    signal askImageChosen()

    // item 局部坐标 (x, y) -> 覆盖层坐标，并夹紧避免菜单越出窗口
    function showAt(item, x, y) {
        var p = Overlay.overlay.mapFromItem(item, x, y)
        var mw = Overlay.overlay ? Overlay.overlay.width : 0
        var mh = Overlay.overlay ? Overlay.overlay.height : 0
        var h = root.height > 0 ? root.height : 120
        root.x = Math.max(6, Math.min(p.x, mw - root.width - 6))
        root.y = Math.max(6, Math.min(p.y, mh - h - 6))
        root.open()
    }

    background: Rectangle {
        radius: Theme.radiusMd
        color: Theme.cardSurface
        border.width: 1
        border.color: Theme.borderHairline
    }

    contentItem: ColumnLayout {
        spacing: 2

        MenuRow {
            visible:root.picture
            icon:"image";label:"查看图片"
            onTriggered:{root.close();root.viewChosen()}
        }
        MenuRow {
            visible:root.picture
            icon:"file";label:"另存为"
            onTriggered:{root.close();root.saveChosen()}
        }
        MenuRow {
            visible:!root.picture
            icon: "copy"
            label: "复制"
            onTriggered: { root.copyChosen(); root.close(); }
        }
        MenuRow {
            visible:root.canRetry
            icon:"refresh";label:"重新生成"
            onTriggered:{root.close();root.retryChosen()}
        }
        MenuRow {
            visible:root.canRecall
            icon:"undo";label:"撤回"
            onTriggered:{root.close();root.recallChosen()}
        }
        MenuRow {
            icon: "reply"
            label: "引用"
            onTriggered: { root.quoteChosen(); root.close(); }
        }
        Rectangle {
            visible:root.canAsk || root.canAskImage
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            Layout.topMargin: 3
            Layout.bottomMargin: 3
            Layout.leftMargin: 4
            Layout.rightMargin: 4
            color: Theme.borderSubtle
        }
        MenuRow {
            visible: root.canAsk
            icon: "at"
            label: "询问 AI"
            accent: true
            onTriggered: { root.askChosen(); root.close(); }
        }
        MenuRow {
            visible: root.canAskImage
            icon: "image"
            label: "让 AI 识图"
            accent: true
            onTriggered: { root.askImageChosen(); root.close(); }
        }
    }

    component MenuRow: Rectangle {
        id: row
        property string icon: ""
        property string label: ""
        property bool accent: false
        signal triggered()

        Layout.fillWidth: true
        Layout.preferredHeight: 30
        radius: Theme.radiusSm
        color: rowArea.containsMouse ? Theme.hoverSurface : "transparent"

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 9
            anchors.rightMargin: 9
            spacing: 9

            LucideIcon {
                width: 14; height: 14
                name: row.icon
                iconColor: row.accent ? Theme.accent : Theme.textSecondary
            }
            Text {
                Layout.fillWidth: true
                text: row.label
                color: row.accent ? Theme.accent : Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: Theme.textSm
            }
        }

        MouseArea {
            id: rowArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: row.triggered()
        }
    }
}
