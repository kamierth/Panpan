import QtQuick
import QtQuick.Layouts
import "../theme"

// 顶部 34px 非模态状态与错误提示横幅（不阻断历史消息阅读与复制）
Rectangle {
    id: root
    readonly property bool isConnecting: connectionState === "connecting"
    readonly property bool isDisconnected: connectionState === "disconnected"
    readonly property bool hasError: errorMessage.length > 0

    property string connectionState: "connected"
    property string errorMessage: ""
    property string endpoint: ""

    signal requestReconnect()
    signal requestLeave()
    signal requestDismissError()

    visible: isConnecting || isDisconnected || hasError
    Layout.fillWidth: true
    Layout.preferredHeight: visible ? 36 : 0
    clip: true

    color: hasError ? Theme.statusDangerBg : Theme.statusWarnBg

    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: root.hasError ? Theme.statusDangerBdr : Theme.statusWarnBdr
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 12
        spacing: 8

        LucideIcon {
            width: 14
            height: 14
            name: root.hasError ? "alert" : (root.isDisconnected ? "wifiOff" : "refresh")
            iconColor: root.hasError ? Theme.statusDanger : Theme.statusWarn
        }

        Text {
            Layout.fillWidth: true
            text: {
                if (root.hasError)
                    return root.errorMessage;
                if (root.isConnecting)
                    return "正在连接服务端 " + root.endpoint + " …";
                if (root.isDisconnected)
                    return "与服务端 " + root.endpoint + " 的连接已断开，消息暂不可发送。";
                return "";
            }
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: 12
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }

        // Disconnected Actions
        Rectangle {
            visible: root.isDisconnected && !root.hasError
            Layout.preferredHeight: 24
            Layout.preferredWidth: reconnLabel.implicitWidth + 18
            radius: Theme.radiusSm
            color: reconnHover.hovered ? Theme.hoverSurface : Theme.cardSurface
            border.width: 1
            border.color: Theme.borderControl

            Text {
                id: reconnLabel
                anchors.centerIn: parent
                text: "立即重连"
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.Medium
            }

            MouseArea {
                id: reconnHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.requestReconnect()
            }
        }

        Rectangle {
            visible: root.isDisconnected && !root.hasError
            Layout.preferredHeight: 24
            Layout.preferredWidth: backLabel.implicitWidth + 14
            radius: Theme.radiusSm
            color: backHover.hovered ? Theme.hoverSurface : "transparent"

            Text {
                id: backLabel
                anchors.centerIn: parent
                text: "返回入房页"
                color: Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 11
            }

            MouseArea {
                id: backHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.requestLeave()
            }
        }

        // Error Dismiss Button
        Rectangle {
            visible: root.hasError
            Layout.preferredWidth: 24
            Layout.preferredHeight: 24
            radius: Theme.radiusSm
            color: dismissHover.hovered ? Theme.hoverSurface : "transparent"

            LucideIcon {
                anchors.centerIn: parent
                width: 12
                height: 12
                name: "close"
                iconColor: Theme.textSecondary
            }

            MouseArea {
                id: dismissHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.requestDismissError()
            }
        }
    }
}
