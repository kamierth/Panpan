import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

// Fluent 2 底线强调消息输入区域 —— 原生支持输入 @ 检索调用本地 AI 角色、Backspace 退格删标签、代码块快捷插入与中文 IME 防误发
Rectangle {
    id: root
    Layout.fillWidth: true
    Layout.preferredHeight: innerFrame.implicitHeight + 22
    color: Theme.contentSurface

    property var roles: []
    property bool connected: true
    property bool aiReady: true

    // 当前选中的 @角色 对象（为空代表普通聊天）
    property var activeRole: null
    property int mentionStartPos: -1
    property string sessionKey: ""
    property string previousKey: ""
    property var drafts: ({})
    onSessionKeyChanged: Qt.callLater(swapDraft)
    function dismissPicker() { mentionPopup.close(); mentionStartPos=-1 }
    function swapDraft() {
        if (previousKey === sessionKey) return
        if (previousKey) drafts[previousKey] = messageInput.text
        previousKey = sessionKey
        activeRole = null
        mentionStartPos = -1
        mentionPopup.close()
        messageInput.text = drafts[sessionKey] || ""
        messageInput.cursorPosition = messageInput.length
    }

    signal sendMessageRequested(string text, string roleId)
    signal manageRolesRequested()

    function setTargetRole(roleObj) {
        root.activeRole = roleObj;
        messageInput.forceActiveFocus();
    }

    function insertQuote(sender, content) {
        var firstLine = content.replace(/\s+/g, " ").trim();
        if (firstLine.length > 48)
            firstLine = firstLine.slice(0, 48) + "…";
        var prefix = "「" + sender + ": " + firstLine + "」\n";
        messageInput.text = prefix + messageInput.text;
        messageInput.cursorPosition = messageInput.text.length;
        messageInput.forceActiveFocus();
    }

    function insertAiFollowup(content) {
        if (!root.activeRole && root.roles && root.roles.length > 0)
            root.activeRole = root.roles[0];
        var snippet = content.trim();
        if (snippet.length > 120)
            snippet = snippet.slice(0, 120) + "…";
        messageInput.text = "针对这段内容：\n" + snippet + "\n请进一步分析：";
        messageInput.cursorPosition = messageInput.text.length;
        messageInput.forceActiveFocus();
    }

    function insertTextAndFocus(str) {
        messageInput.text = str;
        messageInput.cursorPosition = messageInput.text.length;
        messageInput.forceActiveFocus();
    }

    function focusInput() {
        messageInput.forceActiveFocus();
    }

    function openMentionMenu() {
        root.mentionStartPos = -1;
        mentionPopup.filterKeyword = "";
        mentionPopup.highlightedIndex = 0;
        mentionPopup.open();
    }

    function applyChosenRole(roleObj) {
        if (root.mentionStartPos >= 0 && root.mentionStartPos <= messageInput.cursorPosition) {
            var before = messageInput.text.slice(0, root.mentionStartPos);
            var after = messageInput.text.slice(messageInput.cursorPosition);
            messageInput.text = before + after;
            messageInput.cursorPosition = before.length;
        }
        root.mentionStartPos = -1;
        root.activeRole = roleObj;
        messageInput.forceActiveFocus();
    }

    function triggerSend() {
        if (!root.connected)
            return;
        var trimmed = messageInput.text.trim();
        if (trimmed.length === 0 || trimmed.length > 2000)
            return;
        var roleId = root.activeRole ? String(root.activeRole.id) : "";
        root.sendMessageRequested(trimmed, roleId);
        messageInput.text = "";
        root.mentionStartPos = -1;
        mentionPopup.close();
        if (root.activeRole && Theme.autoResetAiTarget)
            root.activeRole = null;
        messageInput.forceActiveFocus();
    }

    // Top 1px Hairline Divider
    Rectangle {
        anchors.top: parent.top
        width: parent.width
        height: 1
        color: Theme.borderSubtle
    }

    RoleMentionPopup {
        id: mentionPopup
        parent: root
        x: 12
        y: -height - 6
        roles: root.roles
        onRoleChosen: function(roleObj) { root.applyChosenRole(roleObj); }
        onManageRolesRequested: root.manageRolesRequested()
    }

    Rectangle {
        id: innerFrame
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        anchors.topMargin: 10
        implicitHeight: frameCol.implicitHeight + 16
        radius: 14
        color: Theme.cardSurface
        border.width: 1
        border.color: messageInput.activeFocus ? Theme.borderControl : Theme.borderHairline
        clip: true

        // Fluent 2 标志性底线焦点强调条
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 0
            color: (messageInput.activeFocus || root.activeRole !== null) ? Theme.accent : Theme.borderControl
        }

        ColumnLayout {
            id: frameCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            anchors.topMargin: 7
            spacing: 4

            // 1. 紧凑工具与上下文状态栏 (24px)
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                // @ AI 角色按钮
                Rectangle {
                    Layout.preferredHeight: 23
                    Layout.preferredWidth: atBtnRow.implicitWidth + 12
                    radius: Theme.radiusSm
                    color: (atHover.hovered || mentionPopup.opened) ? Theme.hoverSurface : "transparent"

                    RowLayout {
                        id: atBtnRow
                        anchors.centerIn: parent
                        spacing: 4
                        LucideIcon { width: 13; height: 13; name: "at"; iconColor: root.activeRole ? Theme.accent : Theme.textSecondary }
                        Text {
                            text: "AI 角色"
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
                    }

                    MouseArea {
                        id: atHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (mentionPopup.opened) {
                                mentionPopup.close();
                            } else {
                                root.mentionStartPos = -1;
                                mentionPopup.filterKeyword = "";
                                mentionPopup.highlightedIndex = 0;
                                mentionPopup.open();
                            }
                        }
                    }
                }

                // 插入代码块按钮
                Rectangle {
                    Layout.preferredHeight: 23
                    Layout.preferredWidth: codeBtnRow.implicitWidth + 12
                    radius: Theme.radiusSm
                    color: codeHover.hovered ? Theme.hoverSurface : "transparent"

                    RowLayout {
                        id: codeBtnRow
                        anchors.centerIn: parent
                        spacing: 4
                        LucideIcon { width: 13; height: 13; name: "code"; iconColor: Theme.textSecondary }
                        Text {
                            text: "代码块"
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
                    }

                    MouseArea {
                        id: codeHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            var tpl = "```C++20\n\n```";
                            var pos = messageInput.cursorPosition;
                            var t = messageInput.text;
                            messageInput.text = t.slice(0, pos) + tpl + t.slice(pos);
                            messageInput.cursorPosition = pos + 9;
                            messageInput.forceActiveFocus();
                        }
                    }
                }

                // 锁定连续追问开关（仅在选中 @角色 时出现）
                Rectangle {
                    visible: root.activeRole !== null
                    Layout.preferredHeight: 22
                    Layout.preferredWidth: pinRow.implicitWidth + 12
                    radius: Theme.radiusSm
                    color: !Theme.autoResetAiTarget ? Theme.accentSoftBg : (pinHover.hovered ? Theme.hoverSurface : "transparent")

                    RowLayout {
                        id: pinRow
                        anchors.centerIn: parent
                        spacing: 4
                        LucideIcon {
                            width: 11; height: 11; name: "pin"
                            iconColor: !Theme.autoResetAiTarget ? Theme.accent : Theme.textMuted
                        }
                        Text {
                            text: Theme.autoResetAiTarget ? "单次提问" : "已锁定追问"
                            color: !Theme.autoResetAiTarget ? Theme.accent : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
                    }

                    MouseArea {
                        id: pinHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Theme.autoResetAiTarget = !Theme.autoResetAiTarget
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    visible: messageInput.length > 1500
                    text: messageInput.length + " / 2000"
                    color: messageInput.length > 2000 ? Theme.statusDanger : Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                }

                Text {
                    text: root.activeRole !== null
                          ? "仅外发本条问题与本地提示词"
                          : (Theme.ctrlEnterToSend ? "Ctrl+Enter 发送" : "Enter 发送 · Shift+Enter 换行")
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }
            }

            // 2. 主编辑行（左侧内嵌 @角色名 × 芯片 + 多行自适应输入框 + 发送按钮）
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                // 当前激活的 @角色 内联标签
                Rectangle {
                    visible: root.activeRole !== null
                    Layout.alignment: Qt.AlignTop
                    Layout.topMargin: 3
                    Layout.preferredHeight: 24
                    Layout.preferredWidth: chipRow.implicitWidth + 12
                    radius: Theme.radiusSm
                    color: Theme.accentSoftBg
                    border.width: 1
                    border.color: Theme.accentSoftBdr

                    RowLayout {
                        id: chipRow
                        anchors.centerIn: parent
                        spacing: 4
                        Text {
                            text: root.activeRole ? ("@" + root.activeRole.name) : ""
                            color: Theme.accent
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            textFormat: Text.PlainText
                        }
                        LucideIcon {
                            width: 11; height: 11
                            name: "close"
                            iconColor: Theme.accent
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.activeRole = null;
                            messageInput.forceActiveFocus();
                        }
                    }
                }

                // 自适应多行文本输入框（使用 Flickable 消除 ScrollView + Basic TextArea 占位符宽度绑定环警告）
                Flickable {
                    id: inputScroll
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(108, Math.max(30, messageInput.contentHeight + 8))
                    contentWidth: width
                    contentHeight: messageInput.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true

                    TextArea.flickable: TextArea {
                        id: messageInput
                        placeholderText: !root.connected
                                         ? "连接已断开，重连后可继续发送消息…"
                                         : (root.activeRole
                                            ? ("向 @" + root.activeRole.name + " 提问…")
                                            : "输入消息，按 @ 选择 AI 角色")
                        placeholderTextColor: Theme.textMuted
                        color: Theme.textPrimary
                        selectionColor: Theme.textSelection
                        selectedTextColor: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 13
                        wrapMode: TextEdit.Wrap
                        textFormat: TextEdit.PlainText
                        selectByMouse: true
                        leftPadding: 2
                        rightPadding: 4
                        topPadding: 4
                        bottomPadding: 4
                        background: Item {}

                        onTextChanged: {
                            // 实时检测光标前刚输入的 @关键词，驱动角色候选弹层
                            var cur = cursorPosition;
                            var before = text.slice(0, cur);
                            var atIdx = before.lastIndexOf("@");
                            if (atIdx >= 0) {
                                var prevChar = atIdx > 0 ? before.charAt(atIdx - 1) : " ";
                                var query = before.slice(atIdx + 1);
                                if ((atIdx === 0 || prevChar === " " || prevChar === "\n")
                                    && query.indexOf(" ") < 0 && query.indexOf("\n") < 0 && query.length <= 16) {
                                    root.mentionStartPos = atIdx;
                                    mentionPopup.filterKeyword = query;
                                    if (!mentionPopup.opened) {
                                        mentionPopup.highlightedIndex = 0;
                                        mentionPopup.open();
                                    }
                                    return;
                                }
                            }
                            if (root.mentionStartPos >= 0) {
                                root.mentionStartPos = -1;
                                mentionPopup.close();
                            }
                        }

                        Keys.onPressed: function(event) {
                            // 中文输入法候选上屏期间绝不拦截键盘事件
                            if (messageInput.inputMethodComposing || messageInput.preeditText.length > 0) {
                                event.accepted = false;
                                return;
                            }

                            // 1. @角色 弹层打开时的键盘导航
                            if (mentionPopup.opened) {
                                if (event.key === Qt.Key_Down) {
                                    mentionPopup.moveHighlight(1);
                                    event.accepted = true;
                                    return;
                                }
                                if (event.key === Qt.Key_Up) {
                                    mentionPopup.moveHighlight(-1);
                                    event.accepted = true;
                                    return;
                                }
                                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Tab) {
                                    if (mentionPopup.confirmHighlighted()) {
                                        event.accepted = true;
                                        return;
                                    }
                                }
                                if (event.key === Qt.Key_Escape) {
                                    mentionPopup.close();
                                    root.mentionStartPos = -1;
                                    event.accepted = true;
                                    return;
                                }
                            }

                            // 2. 光标位于首位按 Backspace 直接移除 @角色 标签
                            if (event.key === Qt.Key_Backspace && messageInput.cursorPosition === 0
                                && messageInput.selectedText.length === 0 && root.activeRole !== null) {
                                root.activeRole = null;
                                event.accepted = true;
                                return;
                            }

                            // 3. 发送快捷键（Enter vs Ctrl+Enter）
                            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                var hasCtrl = (event.modifiers & Qt.ControlModifier) !== 0;
                                var hasShift = (event.modifiers & Qt.ShiftModifier) !== 0;
                                if (Theme.ctrlEnterToSend) {
                                    if (hasCtrl) {
                                        event.accepted = true;
                                        root.triggerSend();
                                    }
                                } else {
                                    if (!hasShift && !hasCtrl) {
                                        event.accepted = true;
                                        root.triggerSend();
                                    }
                                }
                            }
                        }
                    }
                }

                // 发送按钮
                Rectangle {
                    id: sendBtn
                    readonly property bool canSend: root.connected && messageInput.text.trim().length > 0
                                                    && messageInput.length <= 2000
                    Layout.alignment: Qt.AlignBottom
                    Layout.preferredWidth: 70
                    Layout.preferredHeight: 30
                    radius: Theme.radiusSm
                    color: !canSend
                           ? Theme.hoverSurface
                           : (sendArea.pressed ? Theme.accentPressed : (sendArea.hovered ? Theme.accentHover : Theme.accent))

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 5
                        LucideIcon {
                            width: 12; height: 12
                            name: "send"
                            iconColor: sendBtn.canSend ? Theme.accentText : Theme.textMuted
                        }
                        Text {
                            text: root.activeRole ? "提问" : "发送"
                            color: sendBtn.canSend ? Theme.accentText : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: sendArea
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: sendBtn.canSend
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: root.triggerSend()
                    }
                }
            }
        }
    }
}


