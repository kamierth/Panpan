pragma Singleton
import QtQuick

// 浅蓝白明亮桌面主题设计令牌 —— 清透柔和圆角、克制边框与细节、无渐变大卡片，兼顾深色模式
QtObject {
    id: theme

    // 用户界面偏好
    property bool darkMode: false
    property bool compactDensity: false
    property bool ctrlEnterToSend: false
    property bool autoResetAiTarget: true

    // 字体规范
    readonly property string fontUI: "Microsoft YaHei UI"
    readonly property string fontMono: "Consolas"

    readonly property int textXs: 11
    readonly property int textSm: 12
    readonly property int textBase: 13
    readonly property int textMd: 14
    readonly property int textLg: 16
    readonly property int textXl: 19

    // 柔和圆角规范
    readonly property int radiusXs: 6
    readonly property int radiusSm: 8
    readonly property int radiusMd: 11
    readonly property int radiusLg: 14
    readonly property int radiusPill: 17
    readonly property int radiusGroupedInner: 5

    // 消息垂直节奏
    readonly property int msgGroupGap: compactDensity ? 4 : 6
    readonly property int msgClusterGap: compactDensity ? 10 : 14

    // 浅蓝白主视觉色彩体系（浅色：清透浅蓝窗底 + 纯白侧栏/卡片 + 柔和淡蓝画布）
    readonly property color windowBase:     darkMode ? "#131C26" : "#E8F2FC"
    readonly property color windowBorder:   darkMode ? "#253445" : "#C4DCF0"

    readonly property color sidebarSurface: darkMode ? "#17212B" : "#FFFFFF"
    readonly property color contentSurface: darkMode ? "#0E1621" : "#F2F7FC"
    readonly property color headerSurface:  darkMode ? "#17212B" : "#FFFFFF"
    readonly property color cardSurface:    darkMode ? "#1C2733" : "#FFFFFF"
    readonly property color subtleSurface:  darkMode ? "#222E3C" : "#EEF5FC"
    readonly property color hoverSurface:   darkMode ? "#202B36" : "#E4F0FB"
    readonly property color activeSurface:  darkMode ? "#2B5278" : "#D6EAFA"
    readonly property color segmentedTrack: darkMode ? "#101820" : "#E3EFFA"

    // 左栏激活会话色（参考 Telegram Desktop 明亮浅蓝选中态）
    readonly property color activeRoomBg:   darkMode ? "#2B5278" : "#3390EC"
    readonly property color activeRoomSub:  darkMode ? "#B8D4EE" : "#E6F4FF"

    readonly property color codeSurface:    darkMode ? "#131D27" : "#F5F9FD"
    readonly property color codeHeader:     darkMode ? "#192532" : "#E8F2FA"

    readonly property color borderHairline: darkMode ? "#233040" : "#D7E6F4"
    readonly property color borderSubtle:   darkMode ? "#1D2836" : "#E5EFF9"
    readonly property color borderControl:  darkMode ? "#2E3F52" : "#BDD7EE"

    // 左右消息气泡色（他人纯白柔和卡片 + 己方清透浅蓝气泡）
    readonly property color otherBubbleBg:     darkMode ? "#182533" : "#FFFFFF"
    readonly property color otherBubbleBorder: darkMode ? "#233447" : "#DCEAF7"
    readonly property color selfBubbleBg:      darkMode ? "#2B5278" : "#D5ECFF"
    readonly property color selfBubbleBorder:  darkMode ? "#376591" : "#B8DCFA"
    readonly property color aiCardBg:          darkMode ? "#192736" : "#FFFFFF"
    readonly property color aiCardBorder:      darkMode ? "#29425C" : "#C2DFF8"

    // 文字颜色层级
    readonly property color textPrimary:    darkMode ? "#F0F4F8" : "#172330"
    readonly property color textSecondary:  darkMode ? "#93A5B8" : "#566B7F"
    readonly property color textMuted:      darkMode ? "#6A7E94" : "#869AB0"
    readonly property color textSelection:  darkMode ? "#325F8C" : "#B8DEFD"

    // 主强调色 —— 清爽天蓝
    readonly property color accent:         darkMode ? "#5EB5F7" : "#2F8CEB"
    readonly property color accentHover:    darkMode ? "#75C1FA" : "#237FDE"
    readonly property color accentPressed:  darkMode ? "#48A6EE" : "#1A70C9"
    readonly property color accentSoftBg:   darkMode ? "#1B334B" : "#E4F2FE"
    readonly property color accentSoftBdr:  darkMode ? "#2C5278" : "#B9DDFC"
    readonly property color accentText:     "#FFFFFF"

    readonly property color statusOnline:   darkMode ? "#34D399" : "#22C55E"
    readonly property color statusWarn:     darkMode ? "#FBBF24" : "#D97706"
    readonly property color statusWarnBg:   darkMode ? "#2B2314" : "#FFFBEB"
    readonly property color statusWarnBdr:  darkMode ? "#57431A" : "#FDE68A"
    readonly property color statusDanger:   darkMode ? "#F87171" : "#E11D48"
    readonly property color statusDangerBg: darkMode ? "#2D171C" : "#FFF1F2"
    readonly property color statusDangerBdr:darkMode ? "#5C2530" : "#FECDD3"

    // 角色与群组柔和低饱和色板
    readonly property var rolePalette: [
        "#2F8CEB",
        "#38A3A5",
        "#5C7CFA",
        "#4D9078",
        "#7965C1",
        "#D97959"
    ]

    // 优先使用已有内置头像资源（兼容 qrc:/ui 与本地文件直接加载）
    readonly property string appIcon: Qt.resolvedUrl("../assets/brand/icon.png")
    readonly property string mascot: Qt.resolvedUrl("../assets/brand/mascot.png")
    readonly property string defaultPhoto: mascot
    readonly property var defaultUserAvatars: [
        Qt.resolvedUrl("../assets/people/yyx990803.jpg"),
        Qt.resolvedUrl("../assets/people/antfu.jpg"),
        Qt.resolvedUrl("../assets/people/tj.jpg"),
        Qt.resolvedUrl("../assets/people/sindresorhus.jpg"),
        Qt.resolvedUrl("../assets/people/torvalds.jpg"),
        Qt.resolvedUrl("../assets/people/gaearon.jpg")
    ]

    function providerPhoto(provider) {
        if(provider==="custom"||provider==="ark")return defaultPhoto
        let name=["deepseek","openai","gemini","doubao","kimi","glm"].includes(provider)?provider:"deepseek"
        return Qt.resolvedUrl("../assets/people/"+name+".png").toString()
    }
    readonly property var defaultAiAvatars: ["deepseek","doubao","gemini","openai"].map(providerPhoto)

    function aiAvatarForRole(roleId) {
        if (roleId === "role_cr")
            return defaultAiAvatars[0];
        if (roleId === "role_examiner")
            return defaultAiAvatars[1];
        if (roleId === "role_trans")
            return defaultAiAvatars[2];
        if (roleId === "role_arch")
            return defaultAiAvatars[3];
        var sum = 0;
        var s = String(roleId || "");
        for (var i = 0; i < s.length; ++i)
            sum += s.charCodeAt(i);
        return defaultAiAvatars[sum % defaultAiAvatars.length];
    }
}
