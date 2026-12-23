import QtQuick
import QtQuick.Shapes
import "../theme"

// 柔和圆角头像组件 —— 优先加载内置 PNG 头像资源，带抗锯齿圆角遮罩与文字/群组图标回退
Item {
    id: root
    implicitWidth: 36
    implicitHeight: 36

    property string source: ""
    property string fallbackText: ""
    property color fallbackColor: Theme.accent
    property color maskColor: Theme.cardSurface
    property bool isGroup: false
    property bool circle: false
    property int radius: Math.round(Math.min(width, height) * 0.32)
    property int borderWidth: 1
    property color borderColor: Theme.darkMode ? Theme.borderHairline : "#14000000"

    readonly property int effectiveRadius: {
        var half = Math.floor(Math.min(width, height) / 2);
        return circle ? half : Math.min(half, Math.max(4, radius));
    }

    readonly property bool isMascot: source === Theme.mascot
    readonly property bool hasImage: root.source.length > 0 && avatarImg.status === Image.Ready

    function cornerMaskPath(w, h, r) {
        if (w <= 0 || h <= 0 || r <= 0)
            return "";
        return "M 0 0 L " + r + " 0 A " + r + " " + r + " 0 0 0 0 " + r + " Z "
             + "M " + w + " 0 L " + w + " " + r + " A " + r + " " + r + " 0 0 0 " + (w - r) + " 0 Z "
             + "M " + w + " " + h + " L " + (w - r) + " " + h + " A " + r + " " + r + " 0 0 0 " + w + " " + (h - r) + " Z "
             + "M 0 " + h + " L 0 " + (h - r) + " A " + r + " " + r + " 0 0 0 " + r + " " + h + " Z";
    }

    Rectangle {
        anchors.fill: parent
        radius: root.effectiveRadius
        readonly property bool logo: /\/(deepseek|gemini|openai|kimi|glm)\.png$/.test(root.source)
        color: logo ? "white" : root.hasImage ? "transparent" : root.fallbackColor

        Image {
            id: avatarImg
            anchors.margins:parent.logo?Math.round(parent.width*0.13):0
            anchors.fill: parent
            visible: root.source.length > 0
            sourceSize: root.isMascot ? Qt.size(192,192) : Qt.size(Math.max(96, Math.round(root.width * 2)), Math.max(96, Math.round(root.height * 2)))
            source: root.source
            asynchronous: true
            cache: true
            fillMode: Image.PreserveAspectCrop
            smooth: true
            mipmap: true
        }

        LucideIcon {
            visible: !root.hasImage && root.isGroup && root.fallbackText.length === 0
            anchors.centerIn: parent
            width: Math.round(root.width * 0.48)
            height: Math.round(root.height * 0.48)
            name: "users"
            iconColor: "#FFFFFF"
        }

        Text {
            visible: !root.hasImage && (!root.isGroup || root.fallbackText.length > 0)
            anchors.centerIn: parent
            text: root.fallbackText.length > 0 ? root.fallbackText.slice(0, 2) : (root.isGroup ? "群" : "用")
            color: "#FFFFFF"
            font.family: Theme.fontUI
            font.pixelSize: Math.max(10, Math.round(root.height * (root.fallbackText.length > 1 ? 0.34 : 0.40)))
            font.weight: Font.DemiBold
        }
    }

    // 四角矢量反向遮罩，使方形头像 PNG 在纯 QtQuick 下拥有平滑圆角
    Shape {
        anchors.fill: parent
        visible: !root.isMascot && root.hasImage && root.effectiveRadius > 0
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            strokeWidth: -1
            strokeColor: "transparent"
            fillColor: root.maskColor

            PathSvg {
                path: root.cornerMaskPath(root.width, root.height, root.effectiveRadius)
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: root.effectiveRadius
        color: "transparent"
        border.width: root.isMascot ? 0 : root.borderWidth
        border.color: root.borderColor
    }
}
