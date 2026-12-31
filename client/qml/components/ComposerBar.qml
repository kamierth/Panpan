import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

// Fluent 2 底线强调消息输入区域 —— 原生支持输入 @ 检索调用本地 AI 角色、Backspace 退格删标签、代码块快捷插入与中文 IME 防误发
Rectangle {
    id: root

    property var generations:[]
    signal stopRequested(string mid)
    onGenerationsChanged:if(generations.length<2)stopMenu.close()
    component EditAction: MenuItem {
        id: actionRow
        required property string glyph
        required property string keys
        implicitHeight: 32
        leftPadding: 10
        rightPadding: 10
        background: Rectangle {
            radius: Theme.radiusSm
            color: actionRow.enabled && actionRow.highlighted ? Theme.hoverSurface : "transparent"
        }
        contentItem: RowLayout {
            spacing: 9
            opacity: actionRow.enabled ? 1 : 0.42
            LucideIcon {
                Layout.preferredWidth: 15
                Layout.preferredHeight: 15
                name: actionRow.glyph
                iconColor: Theme.textSecondary
            }
            Text {
                Layout.fillWidth: true
                text: actionRow.text
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 13
            }
            Text {
                text: actionRow.keys
                color: Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 11
            }
        }
    }
    component EditSeparator: MenuSeparator {
        padding: 4
        leftPadding: 9
        rightPadding: 9
        contentItem: Rectangle { implicitHeight: 1; color: Theme.borderHairline }
    }
    Layout.fillWidth: true
    Layout.preferredHeight: innerFrame.implicitHeight + 22
    color: Theme.contentSurface

    property var roles: []
    property bool allowAttachments: true
    property bool allowImages: allowAttachments
    property bool allowFiles: allowAttachments
    property var pendingImage: null         // { fid, name } or { localUrl, name }
    property bool targetSupportsVision: true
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
        reply=null
        previousKey = sessionKey
        activeRole = null
        pendingImage = null
        mentionStartPos = -1
        mentionPopup.close()
        messageInput.text = drafts[sessionKey] || ""
        messageInput.cursorPosition = messageInput.length
    }

    signal sendMessageRequested(string text, string roleId, var imageAttachment)
    signal manageRolesRequested()
    signal attach(bool picture)

    function setTargetRole(roleObj) {
        root.activeRole = roleObj;
        messageInput.forceActiveFocus();
    }

    property var reply:null
    function insertQuote(mid,sender,content,picture){
        reply={mid:mid,label:sender+" · "+(picture?"[图片]":content.replace(/\s+/g," ").slice(0,150))}
        messageInput.forceActiveFocus()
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

    function restoreRecall(text){
        insertTextAndFocus((messageInput.text?messageInput.text+"\n":"")+text)
    }
    function insertTextAndFocus(str) {
        messageInput.text = str;
        messageInput.cursorPosition = messageInput.text.length;
        messageInput.forceActiveFocus();
    }

    function focusInput() {
        messageInput.forceActiveFocus();
    }

    // 粘贴（Ctrl+V 与右键菜单共用）：剪贴板含图片时进入 pendingImage 预览（截图优先），否则普通文字粘贴。
    function pasteFromClipboard() {
        if (!root.connected || demoMode || !root.allowImages) {
            messageInput.paste();
            return;
        }
        var img = wire.clipboardImage();
        if (img && img.handled) return;
        if (img && img.url) {
            root.pendingImage = { localUrl: img.url, name: img.name || "粘贴图片.png" };
        } else {
            messageInput.paste();
        }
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
        if (!root.connected || (root.pendingImage && !root.targetSupportsVision))
            return;
        var trimmed = messageInput.text.trim();
        if ((trimmed.length === 0 && root.pendingImage === null) || messageInput.length > 2000)
            return;
        var roleId = root.activeRole ? String(root.activeRole.id) : "";
        root.sendMessageRequested(trimmed, roleId, root.pendingImage);
        root.reply=null
        root.pendingImage = null;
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
                visible: root.allowImages || root.allowFiles || messageInput.length>1800

                Repeater {
                    model: {
                        var btns = []
                        if (root.allowImages) btns.push("image")
                        if (root.allowFiles) btns.push("file")
                        return btns
                    }
                    ToolButton {
                        implicitWidth:32;implicitHeight:28
                        enabled:root.connected && !demoMode
                        contentItem:LucideIcon {name:modelData;iconColor:parent.hovered?Theme.accent:Theme.textSecondary}
                        background:Rectangle {radius:6;color:parent.hovered?Theme.hoverSurface:"transparent"}
                        PanTip { visible: parent.hovered; text: modelData==="image"?"发送图片":"发送文件"; delay: 400 }
                        onClicked:root.attach(modelData==="image")
                    }
                }
                Item {Layout.fillWidth:true}
                Text {visible:messageInput.length>1800;text:messageInput.length+" / 2000";color:Theme.textSecondary}
            }
            Rectangle {
                visible:!!root.reply;Layout.fillWidth:true;implicitHeight:32;radius:7;color:Theme.subtleSurface
                RowLayout {
                    anchors.fill:parent;anchors.leftMargin:10;anchors.rightMargin:6;spacing:8
                    LucideIcon {name:"reply";iconColor:Theme.textSecondary}
                    Text {text:root.reply?.label||"";Layout.fillWidth:true;elide:Text.ElideRight;textFormat:Text.PlainText;font.family:Theme.fontUI;font.pixelSize:12;color:Theme.textSecondary}
                    ToolButton {
                        implicitWidth:24;implicitHeight:24
                        contentItem:LucideIcon {name:"close";iconColor:Theme.textSecondary}
                        background:Rectangle {radius:5;color:parent.hovered?Theme.hoverSurface:"transparent"}
                        onClicked:root.reply=null
                    }
                }
            }
            // 1.5 待发送图片附件芯片
            Rectangle {
                readonly property bool localPreview: !!root.pendingImage?.localUrl
                id: attachmentPreview
                visible: root.pendingImage !== null
                Layout.fillWidth: true
                Layout.preferredHeight: localPreview ? 76 : 28
                radius: 8
                color: Theme.subtleSurface
                border.width: 1
                border.color: Theme.borderHairline

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 5
                    spacing: 6
                    Image {
                        objectName: "pasteThumbnail"
                        visible: attachmentPreview.localPreview
                        Layout.preferredWidth: 84
                        Layout.preferredHeight: 64
                        sourceSize: Qt.size(168,128)
                        fillMode: Image.PreserveAspectFit
                        autoTransform: true
                        asynchronous: true
                        cache: false
                        source: root.pendingImage?.localUrl || ""
                    }
                    LucideIcon {
                        visible: !attachmentPreview.localPreview
                        width: 13; height: 13
                        name: "image"
                        iconColor: Theme.textSecondary
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.pendingImage ? (root.pendingImage.name || "图片") : ""
                        elide: Text.ElideRight
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        textFormat: Text.PlainText
                    }
                    Rectangle {
                        width: 18; height: 18
                        radius: 4
                        color: imgCloseArea.containsMouse ? Theme.hoverSurface : "transparent"
                        LucideIcon {
                            anchors.centerIn: parent
                            width: 11; height: 11
                            name: "close"
                            iconColor: Theme.textSecondary
                        }
                        MouseArea {
                            id: imgCloseArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.pendingImage = null
                        }
                    }
                }
            }
            // 1.6 不支持视觉的模型提示
            Rectangle {
                visible: root.pendingImage !== null && !root.targetSupportsVision
                Layout.fillWidth: true
                Layout.preferredHeight: visionWarnRow.implicitHeight + 12
                radius: 8
                color: Theme.statusWarnBg
                border.width: 1
                border.color: Theme.statusWarnBdr

                RowLayout {
                    id: visionWarnRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 6
                    LucideIcon {
                        Layout.alignment: Qt.AlignTop
                        width: 13; height: 13
                        name: "alert"
                        iconColor: Theme.statusWarn
                    }
                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        text: "当前 AI 模型不支持多模态识图，请切换到支持视觉的模型（如 Gemini、豆包或 GPT）"
                        color: Theme.statusWarn
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        textFormat: Text.PlainText
                    }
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
                        persistentSelection: editMenu.visible
                        ContextMenu.menu: Menu {
                            id: editMenu
                            popupType: Popup.Item
                            width: 182
                            margins: 7
                            padding: 5
                            background: Rectangle {
                                radius: Theme.radiusMd
                                color: Theme.cardSurface
                                border.color: Theme.borderHairline
                            }
                            readonly property bool hasSelection: messageInput.selectionStart !== messageInput.selectionEnd
                            property bool canPasteImage: false
                            onAboutToShow: editMenu.canPasteImage = !demoMode && root.connected && root.allowImages && wire.clipboardHasImage()
                            EditAction { text:"撤销"; glyph:"undo"; keys:"Ctrl+Z"; enabled:messageInput.canUndo; onTriggered:messageInput.undo() }
                            EditAction { text:"重做"; glyph:"redo"; keys:"Ctrl+Y"; enabled:messageInput.canRedo; onTriggered:messageInput.redo() }
                            EditSeparator {}
                            EditAction { text:"剪切"; glyph:"cut"; keys:"Ctrl+X"; enabled:editMenu.hasSelection; onTriggered:messageInput.cut() }
                            EditAction { text:"复制"; glyph:"copy"; keys:"Ctrl+C"; enabled:editMenu.hasSelection; onTriggered:messageInput.copy() }
                            EditAction { text:"粘贴"; glyph:"paste"; keys:"Ctrl+V"; enabled:messageInput.canPaste || editMenu.canPasteImage; onTriggered:root.pasteFromClipboard() }
                            EditAction { text:"删除"; glyph:"trash"; keys:"Del"; enabled:editMenu.hasSelection; onTriggered:messageInput.remove(messageInput.selectionStart,messageInput.selectionEnd) }
                            EditSeparator {}
                            EditAction { text:"全选"; glyph:"selectAll"; keys:"Ctrl+A"; enabled:messageInput.length>0; onTriggered:messageInput.selectAll() }
                        }
                        placeholderText: !root.connected
                                         ? "连接已断开，重连后可继续发送消息…"
                                         : (root.activeRole
                                            ? ("向 @" + root.activeRole.name + " 提问…")
                                            : "输入消息…")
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
                            if (atIdx >= 0 && root.roles.length > 0) {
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

                            // 0. 剪贴板图片粘贴（截图优先）：Ctrl+V 时若剪贴板有图，进入 pendingImage 预览
                            if (event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier)) {
                                root.pasteFromClipboard();
                                event.accepted = true;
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

                Button {
                    id:stopButton;objectName:"stopGeneration"
                    visible:root.generations.length>0
                    Layout.alignment:Qt.AlignBottom
                    Layout.preferredWidth:66;Layout.preferredHeight:30
                    text:"停止";hoverEnabled:true
                    Accessible.name:"停止生成"
                    PanTip {visible:stopButton.hovered;text:"停止生成";delay:350}
                    background:Rectangle {
                        radius:Theme.radiusSm;color:stopButton.hovered?Theme.hoverSurface:Theme.cardSurface
                        border.color:Theme.borderHairline
                    }
                    contentItem:Row {
                        spacing:6
                        Rectangle {anchors.verticalCenter:parent.verticalCenter;width:10;height:10;radius:2;color:Theme.textSecondary}
                        Text {anchors.verticalCenter:parent.verticalCenter;text:"停止";font.family:Theme.fontUI;font.pixelSize:12;color:Theme.textPrimary}
                    }
                    onClicked:{
                        if(root.generations.length===1)root.stopRequested(root.generations[0].mid)
                        else stopMenu.open()
                    }
                    Popup {
                        id:stopMenu;objectName:"stopMenu"
                        x:stopButton.width-width;y:-height-6;width:210;padding:5;margins:6;focus:true
                        height:Math.min(240,root.generations.length*34+10)+36
                        background:Rectangle {color:Theme.cardSurface;border.color:Theme.borderHairline;radius:Theme.radiusMd}
                        contentItem:ColumnLayout {
                            spacing:2
                            ListView {
                                Layout.fillHeight:true;Layout.fillWidth:true;clip:true
                                model:root.generations;boundsBehavior:Flickable.StopAtBounds
                                ScrollBar.vertical:ScrollBar{}
                                delegate:ItemDelegate {
                                    id:task
                                    required property var modelData
                                    width:ListView.view.width;height:34;hoverEnabled:true
                                    background:Rectangle {radius:6;color:task.hovered?Theme.hoverSurface:"transparent"}
                                    contentItem:Text {
                                        text:"停止 "+task.modelData.name+(root.generations.filter(q=>q.bid===task.modelData.bid).length>1?" · "+task.modelData.mid:"")
                                        textFormat:Text.PlainText;color:Theme.textPrimary;font.family:Theme.fontUI;font.pixelSize:13;elide:Text.ElideRight
                                    }
                                    onClicked:{stopMenu.close();root.stopRequested(modelData.mid)}
                                }
                            }
                            ItemDelegate {
                                id:allTasks;Layout.fillWidth:true;Layout.preferredHeight:34;hoverEnabled:true
                                background:Rectangle {radius:6;color:allTasks.hovered?Theme.hoverSurface:"transparent"}
                                contentItem:Text {text:"全部停止";color:Theme.statusDanger;font.family:Theme.fontUI;font.pixelSize:13}
                                onClicked:{stopMenu.close();for(let job of root.generations)root.stopRequested(job.mid)}
                            }
                        }
                    }
                }
                // 发送按钮
                Rectangle {
                    id: sendBtn
                    readonly property bool canSend: root.connected && (!root.pendingImage || root.targetSupportsVision) && (messageInput.text.trim().length > 0 || root.pendingImage !== null)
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


