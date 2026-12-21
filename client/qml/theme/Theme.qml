pragma Singleton
import QtQuick

// 明亮浅蓝 Telegram 现代桌面设计令牌 —— 清爽通透浅蓝主调 + 柔和圆角体系 + Telegram 夜间深蓝支持
QtObject {
    id: theme

    // 用户偏好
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

    // 柔和圆角规范（告别尖锐棱角，圆润且克制耐看）
    readonly property int radiusXs: 6
    readonly property int radiusSm: 9
    readonly property int radiusMd: 12
    readonly property int radiusLg: 14
    readonly property int radiusPill: 18
    readonly property int radiusGroupedInner: 5

    // 间距规范
    readonly property int msgGroupGap: compactDensity ? 3 : 4
    readonly property int msgClusterGap: compactDensity ? 9 : 13

    // 明亮浅蓝主视觉色彩体系（浅色：清透天蓝底 + 纯白卡片；深色：Telegram 经典深海夜蓝）
    readonly property color windowBase:     darkMode ? "#131C26" : "#DFEFFC"
    readonly property color windowBorder:   darkMode ? "#253445" : "#BFE0F7"

    readonly property color sidebarSurface: darkMode ? "#17212B" : "#FFFFFF"
    readonly property color contentSurface: darkMode ? "#0E1621" : "#EDF6FD"
    readonly property color headerSurface:  darkMode ? "#17212B" : "#FFFFFF"
    readonly property color cardSurface:    darkMode ? "#1C2733" : "#FFFFFF"
    readonly property color subtleSurface:  darkMode ? "#242F3D" : "#F0F6FC"
    readonly property color hoverSurface:   darkMode ? "#202B36" : "#E6F2FC"
    readonly property color activeSurface:  darkMode ? "#2B5278" : "#D6EBFA"
    readonly property color segmentedTrack: darkMode ? "#101820" : "#E2EEF9"

    // Telegram 左栏激活会话高亮蓝（对应参考截图清透天青蓝）
    readonly property color activeRoomBg:   darkMode ? "#2B5278" : "#3A94CE"
    readonly property color activeRoomSub:  darkMode ? "#B8D4EE" : "#E4F4FF"

    readonly property color codeSurface:    darkMode ? "#131D27" : "#F4F9FD"
    readonly property color codeHeader:     darkMode ? "#192532" : "#E8F2FA"

    readonly property color borderHairline: darkMode ? "#233040" : "#D6E6F4"
    readonly property color borderSubtle:   darkMode ? "#1D2836" : "#E4F0FA"
    readonly property color borderControl:  darkMode ? "#2E3F52" : "#BFD8EE"

    // 消息气泡色彩（他人纯白柔和卡片 + 己方清爽浅天蓝气泡）
    readonly property color otherBubbleBg:     darkMode ? "#182533" : "#FFFFFF"
    readonly property color otherBubbleBorder: darkMode ? "#233447" : "#DAEAFA"
    readonly property color selfBubbleBg:      darkMode ? "#2B5278" : "#D4ECFF"
    readonly property color selfBubbleBorder:  darkMode ? "#376591" : "#B8DDFB"
    readonly property color aiCardBg:          darkMode ? "#192736" : "#FFFFFF"
    readonly property color aiCardBorder:      darkMode ? "#29425C" : "#C4E0F9"

    // 文字颜色层级
    readonly property color textPrimary:    darkMode ? "#F0F4F8" : "#16222F"
    readonly property color textSecondary:  darkMode ? "#93A5B8" : "#566B7F"
    readonly property color textMuted:      darkMode ? "#6A7E94" : "#879BB0"
    readonly property color textSelection:  darkMode ? "#325F8C" : "#B8DEFD"

    // 主强调色 —— 明快清爽天蓝
    readonly property color accent:         darkMode ? "#5EB5F7" : "#3290EC"
    readonly property color accentHover:    darkMode ? "#75C1FA" : "#2481DC"
    readonly property color accentPressed:  darkMode ? "#48A6EE" : "#1A72C7"
    readonly property color accentSoftBg:   darkMode ? "#1B334B" : "#E3F2FD"
    readonly property color accentSoftBdr:  darkMode ? "#2C5278" : "#B8DEFC"
    readonly property color accentText:     "#FFFFFF"

    readonly property color statusOnline:   darkMode ? "#34D399" : "#22C55E"
    readonly property color statusWarn:     darkMode ? "#FBBF24" : "#D97706"
    readonly property color statusWarnBg:   darkMode ? "#2B2314" : "#FFFBEB"
    readonly property color statusWarnBdr:  darkMode ? "#57431A" : "#FDE68A"
    readonly property color statusDanger:   darkMode ? "#F87171" : "#E11D48"
    readonly property color statusDangerBg: darkMode ? "#2D171C" : "#FFF1F2"
    readonly property color statusDangerBdr:darkMode ? "#5C2530" : "#FECDD3"

    // 内置 CC0 默认头像列表（供用户注册/资料编辑与角色选择使用）
    readonly property var defaultUserAvatars: [
        "qrc:/ui/assets/avatars/user_01.png",
        "qrc:/ui/assets/avatars/user_02.png",
        "qrc:/ui/assets/avatars/user_03.png",
        "qrc:/ui/assets/avatars/user_04.png",
        "qrc:/ui/assets/avatars/user_05.png",
        "qrc:/ui/assets/avatars/user_06.png"
    ]

    readonly property var defaultAiAvatars: [
        "qrc:/ui/assets/avatars/ai_01.png",
        "qrc:/ui/assets/avatars/ai_02.png",
        "qrc:/ui/assets/avatars/ai_03.png",
        "qrc:/ui/assets/avatars/ai_04.png",
        "qrc:/ui/assets/avatars/user_03.png",
        "qrc:/ui/assets/avatars/user_06.png"
    ]
}
