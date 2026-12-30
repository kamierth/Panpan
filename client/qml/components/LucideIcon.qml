import QtQuick
import QtQuick.Shapes

// 统一风格矢量图标组件（Lucide Icons ISC 开源许可证，24x24 规范网格）
Item {
    id: root
    property string name: "message"
    property color iconColor: "#566B7F"
    property real strokeW: 1.75
    implicitWidth: 16
    implicitHeight: 16

    function svgPathFor(n) {
        switch (n) {
        case "undo": return "M9 5L3 11l6 6 M3 11h11a7 7 0 0 1 7 7v1"
        case "redo": return "M15 5l6 6-6 6 M21 11H10a7 7 0 0 0-7 7v1"
        case "cut": return "M9 6a3 3 0 1 1-6 0 3 3 0 1 1 6 0 M9 18a3 3 0 1 1-6 0 3 3 0 1 1 6 0 M8 8l13 13 M8 16L21 3"
        case "paste": return "M9 3h6v4H9z M9 5H6q-2 0-2 2v12q0 2 2 2h12q2 0 2-2V7q0-2-2-2h-3 M8 12h8 M8 16h5"
        case "selectAll": return "M7 3H4v3 M10 3h4 M17 3h3v3 M4 10v4 M20 10v4 M4 18v3h3 M10 21h4 M17 21h3v-3 M8 8h8v8H8z"
        case "image": return "M5 3h14q2 0 2 2v14q0 2-2 2H5q-2 0-2-2V5q0-2 2-2 M3 17l5-5 4 4 4-5 5 6 M10 8a1.5 1.5 0 1 0-3 0 1.5 1.5 0 1 0 3 0"
        case "file": return "M3 7V5q0-2 2-2h5l3 3h6q2 0 2 2v10q0 2-2 2H5q-2 0-2-2V7 M3 9h18"
        case "menu":
            return "M4 6h16 M4 12h16 M4 18h16";
        case "search":
            return "M19 11a8 8 0 1 1-16 0 8 8 0 0 1 16 0z M21 21l-4.35-4.35";
        case "pencil":
            return "M17 3a2.83 2.83 0 1 1 4 4L7.5 20.5 2 22l1.5-5.5L17 3z";
        case "user":
            return "M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2 M16 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0z";
        case "userPlus":
            return "M16 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2 M12.5 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0z M20 8v6 M23 11h-6";
        case "lock":
            return "M5 11h14a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-7a2 2 0 0 1 2-2z M7 11V7a5 5 0 0 1 10 0v4";
        case "camera":
            return "M23 19a2 2 0 0 1-2 2H3a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h4l2-3h6l2 3h4a2 2 0 0 1 2 2z M16 13a4 4 0 1 1-8 0 4 4 0 0 1 8 0z";
        case "upload":
            return "M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4 M17 8l-5-5-5 5 M12 3v12";
        case "message":
            return "M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z";
        case "info":
            return "M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0z M12 16v-4 M12 8h.02";
        case "hash":
            return "M4 9h16 M4 15h16 M10 3L8 21 M16 3l-2 18";
        case "at":
            return "M16 12a4 4 0 1 1-8 0 4 4 0 0 1 8 0z M16 8v5a3 3 0 0 0 6 0v-1a10 10 0 1 0-4 8";
        case "code":
            return "M16 18l6-6-6-6 M8 6l-6 6 6 6";
        case "copy":
            return "M11 9h9a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2h-9a2 2 0 0 1-2-2v-9a2 2 0 0 1 2-2z M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1";
        case "check":
            return "M20 6L9 17l-5-5";
        case "reply":
            return "M9 17l-5-5 5-5 M20 18v-2a4 4 0 0 0-4-4H4";
        case "more":
            return "M12 12h.05 M19 12h.05 M5 12h.05";
        case "panelLeft":
            return "M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z M9 3v18";
        case "panelRight":
            return "M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z M15 3v18";
        case "settings":
            return "M12 9.2a2.8 2.8 0 1 0 0 5.6 2.8 2.8 0 0 0 0-5.6z M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09a1.65 1.65 0 0 0-1.08-1.51 1.65 1.65 0 0 0-1.82.33l-.06.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09a1.65 1.65 0 0 0 1.51-1.08 1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z";
        case "users":
            return "M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2 M13 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0z M22 21v-2a4 4 0 0 0-3-3.87 M16 3.13a4 4 0 0 1 0 7.75";
        case "sliders":
            return "M4 21v-7 M4 10V3 M12 21v-9 M12 8V3 M20 21v-5 M20 12V3 M2 14h4 M10 8h4 M18 16h4";
        case "plus":
            return "M12 5v14 M5 12h14";
        case "edit":
            return "M12 20h9 M16.5 3.5a2.12 2.12 0 0 1 3 3L7 19l-4 1 1-4L16.5 3.5z";
        case "trash":
            return "M3 6h18 M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6 M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2";
        case "logout":
            return "M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4 M16 17l5-5-5-5 M21 12H9";
        case "send":
            return "M22 2L11 13 M22 2l-7 20-4-9-9-4 20-7z";
        case "chevronDown":
            return "M6 9l6 6 6-6";
        case "chevronRight":
            return "M9 18l6-6-6-6";
        case "close":
            return "M18 6L6 18 M6 6l12 12";
        case "alert":
            return "M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0z M12 8v4 M12 16h.02";
        case "refresh":
            return "M23 4v6h-6 M1 20v-6h6 M3.51 9a9 9 0 0 1 14.85-3.36L23 10 M1 14l4.64 4.36A9 9 0 0 0 20.49 15";
        case "wifiOff":
            return "M1 1l22 22 M16.72 11.06A10.94 10.94 0 0 1 19 12.55 M5 12.55a10.94 10.94 0 0 1 5.17-2.39 M10.71 5.05A16 16 0 0 1 22.58 9 M1.42 9a15.91 15.91 0 0 1 4.7-2.88 M8.53 16.11a6 6 0 0 1 6.95 0 M12 20h.02";
        case "sun":
            return "M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0z M12 1v2 M12 21v2 M4.22 4.22l1.42 1.42 M18.36 18.36l1.42 1.42 M1 12h2 M21 12h2 M4.22 19.78l1.42-1.42 M18.36 5.64l1.42-1.42";
        case "moon":
            return "M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z";
        case "eye":
            return "M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z M15 12a3 3 0 1 1-6 0 3 3 0 0 1 6 0z";
        case "eyeOff":
            return "M17.94 17.94A10.07 10.07 0 0 1 12 20c-7 0-11-8-11-8a18.45 18.45 0 0 1 5.06-5.94 M9.9 4.24A9.12 9.12 0 0 1 12 4c7 0 11 8 11 8a18.5 18.5 0 0 1-2.16 3.19 M1 1l22 22";
        case "pin":
            return "M12 17v5 M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 1 1 0 0 0 1-1V4a1 1 0 0 0-1-1H8a1 1 0 0 0-1 1v1a1 1 0 0 0 1 1 1 1 0 0 1 1 1z";
        case "arrowRight":
            return "M5 12h14 M12 5l7 7-7 7";
        default:
            return "M12 5v14 M5 12h14";
        }
    }

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            fillColor: "transparent"
            strokeColor: root.iconColor
            strokeWidth: root.name === "more" ? 2.8 : root.strokeW
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            scale: Qt.size(root.width / 24.0, root.height / 24.0)

            PathSvg {
                path: root.svgPathFor(root.name)
            }
        }
    }
}
