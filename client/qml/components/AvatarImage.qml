import QtQuick
import QtQuick.Effects
import "../theme"

// 圆形高清图片头像组件 —— 支持内置 CC0 默认头像、用户上传本地 PNG/JPG 照片自动抗锯齿圆裁切、Telegram 蓝环与在线圆点
Item {
    id: root
    implicitWidth: 40
    implicitHeight: 40

    property string source: ""
    property string fallbackText: "U"
    property color fallbackColor: "#5AA9E6"
    property bool showRing: false
    property bool showOnlineDot: false
    property color dotBorderColor: Theme.cardSurface

    // Telegram 个人资料外层浅蓝环
    Rectangle {
        visible: root.showRing
        anchors.fill: parent
        anchors.margins: -3
        radius: width / 2
        color: "transparent"
        border.width: 1.6
        border.color: Theme.accent
    }

    // 底层圆形兜底色块（无图或加载失败时优雅回退）
    Rectangle {
        id: fallbackCircle
        anchors.fill: parent
        radius: width / 2
        color: root.fallbackColor
        visible: avatarImg.status !== Image.Ready || root.source.length === 0

        Text {
            anchors.centerIn: parent
            text: root.fallbackText.length > 0 ? root.fallbackText.slice(0, 2).toUpperCase() : "U"
            color: "#FFFFFF"
            font.family: Theme.fontUI
            font.pixelSize: Math.max(11, Math.round(root.width * 0.38))
            font.weight: Font.DemiBold
        }
    }

    // 原始图像源（隐藏，由 MultiEffect 进行 GPU 抗锯齿圆形遮罩）
    Image {
        id: avatarImg
        anchors.fill: parent
        source: root.source
        fillMode: Image.PreserveAspectCrop
        smooth: true
        mipmap: true
        asynchronous: true
        visible: false
    }

    // 圆形遮罩纹理
    Item {
        id: circleMask
        width: root.width
        height: root.height
        layer.enabled: true
        layer.smooth: true
        visible: false

        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: "#000000"
        }
    }

    // Qt 6 原生 MultiEffect 圆形平滑裁切
    MultiEffect {
        anchors.fill: avatarImg
        source: avatarImg
        visible: avatarImg.status === Image.Ready && root.source.length > 0
        maskEnabled: true
        maskSource: circleMask
        maskThresholdMin: 0.5
        maskSpreadAtMin: 1.0
    }

    // 细微内描边让浅底头像边缘更精致
    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: "transparent"
        border.width: 1
        border.color: Theme.darkMode ? "#22FFFFFF" : "#14000000"
    }

    // 右下角在线状态绿点
    Rectangle {
        visible: root.showOnlineDot
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        width: Math.max(10, Math.round(root.width * 0.28))
        height: width
        radius: width / 2
        color: Theme.statusOnline
        border.width: 2
        border.color: root.dotBorderColor
    }
}
