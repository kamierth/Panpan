import QtQuick
import QtQuick.Layouts
import "../theme"

// 高性能消息行委托 —— 支持时间分隔、系统通知、他人/自己/AI 消息、连续发言 6px/2px 咬合圆角、代码块、自由拖选文本、悬停快捷栏与右键菜单
Item {
    id: root
    width: ListView.view ? ListView.view.width : 640
    height: innerLoader.height + topGap

    required property int index
    required property string msgId
    required property string senderName
    required property string senderAvatar
    required property string senderColor
    required property string msgKind
    required property string targetRole
    required property string msgTime
    required property string rawText
    required property var segments
    required property bool isOwn
    required property bool groupedWithPrev
    required property bool groupedWithNext

    signal copyRequested(string text)
    signal quoteRequested(string sender, string text)
    signal askAiRequested(string text)
    signal contextMenuRequested(real sceneX, real sceneY, string raw, string selected, string sender)

    readonly property bool isDivider: msgKind === "time" || msgKind === "system"
    readonly property bool isAI: msgKind === "ai"
    readonly property int topGap: index === 0 ? 4 : (groupedWithPrev ? Theme.msgGroupGap : Theme.msgClusterGap)

    property string currentSelection: ""
    property bool flashCopied: false

    readonly property bool hasCodeSegment: {
        var list = root.segments ? root.segments : [];
        for (var i = 0; i < list.length; ++i) {
            if (list[i].type === "code")
                return true;
        }
        return false;
    }

    readonly property int maxBubbleWidth: hasCodeSegment
                                          ? Math.max(260, Math.min(580, Math.round(root.width * 0.76)))
                                          : Math.max(220, Math.min(520, Math.round(root.width * 0.68)))

    // Measure natural single-line width for crisp shrink-wrapping
    TextMetrics {
        id: singleLineMetrics
        font.family: Theme.fontUI
        font.pixelSize: Theme.textBase
        text: root.rawText.indexOf("\n") >= 0 ? root.rawText.slice(0, root.rawText.indexOf("\n")) : root.rawText
    }

    readonly property bool isMultiLineOrCode: hasCodeSegment || root.rawText.indexOf("\n") >= 0
                                              || (singleLineMetrics.advanceWidth + 28 > maxBubbleWidth)

    readonly property int resolvedBubbleWidth: isMultiLineOrCode
                                               ? maxBubbleWidth
                                               : Math.max(44, Math.min(maxBubbleWidth, Math.ceil(singleLineMetrics.advanceWidth) + 28))

    Timer {
        id: copyFlashTimer
        interval: 1200
        repeat: false
        onTriggered: root.flashCopied = false
    }

    // HoverHandler passively tracks mouse hover WITHOUT blocking TextEdit mouse drag selection!
    HoverHandler {
        id: rowHover
    }

    // Right-click handler that doesn't interfere with left-click drag text selection
    TapHandler {
        acceptedButtons: Qt.RightButton
        onTapped: function(eventPoint) {
            if (root.isDivider)
                return;
            var pt = root.mapToItem(null, eventPoint.position.x, eventPoint.position.y);
            root.contextMenuRequested(pt.x, pt.y, root.rawText, root.currentSelection, root.senderName);
        }
    }

    Item {
        id: innerLoader
        anchors.top: parent.top
        anchors.topMargin: root.topGap
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.isDivider ? dividerRow.height : chatRow.height

        // ── A. 时间分隔线 / 系统消息 ──
        Item {
            id: dividerRow
            visible: root.isDivider
            width: parent.width
            height: 24

            RowLayout {
                visible: root.msgKind === "time"
                anchors.centerIn: parent
                width: Math.min(parent.width - 64, 340)
                spacing: 10
                Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }
                Text {
                    text: root.rawText
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                }
                Rectangle { Layout.fillWidth: true; height: 1; color: Theme.borderSubtle }
            }

            Text {
                visible: root.msgKind === "system"
                anchors.centerIn: parent
                text: root.rawText
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 11
                textFormat: Text.PlainText
            }
        }

        // ── B. 正常聊天消息（他人 / 自己 / AI 角色） ──
        Item {
            id: chatRow
            visible: !root.isDivider
            width: parent.width
            height: msgColumn.height

            // 左侧头像（他人或 AI 角色，连续发言后续行隐藏头像但保留对齐轴线）
            Rectangle {
                id: leftAvatar
                visible: !root.isOwn && !root.groupedWithPrev
                x: 18
                y: 2
                width: 30
                height: 30
                radius: 5
                color: root.isAI ? Theme.subtleSurface : (root.senderColor.length > 0 ? root.senderColor : "#4E6E58")
                border.width: root.isAI ? 1 : 0
                border.color: Theme.borderHairline

                Text {
                    anchors.centerIn: parent
                    text: root.senderAvatar
                    color: root.isAI ? Theme.accent : "#FFFFFF"
                    font.family: root.isAI && root.senderAvatar.length > 1 ? Theme.fontMono : Theme.fontUI
                    font.pixelSize: 12
                    font.weight: root.isAI ? Font.Bold : Font.Medium
                }
            }

            Column {
                id: msgColumn
                x: root.isOwn ? (parent.width - 18 - width) : (18 + 30 + 10)
                width: Math.max(headerRow.visible ? headerRow.implicitWidth : 0, cardBox.width)
                spacing: 3

                // 消息元数据头（同一人连续发言时自动隐藏）
                Row {
                    id: headerRow
                    visible: !root.groupedWithPrev
                    anchors.right: root.isOwn ? parent.right : undefined
                    spacing: 6

                    Text {
                        visible: !root.isOwn
                        text: root.senderName
                        color: root.isAI ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.weight: root.isAI ? Font.DemiBold : Font.Medium
                        textFormat: Text.PlainText
                    }

                    // AI 角色轻量标记（克制无彩色大胶囊）
                    Text {
                        visible: root.isAI
                        text: "AI 角色"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }

                    // @角色 提问目标指示
                    Text {
                        visible: root.targetRole.length > 0
                        text: "@" + root.targetRole
                        color: Theme.accent
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        textFormat: Text.PlainText
                    }

                    Text {
                        text: root.msgTime
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                    }
                }

                // 消息内容卡片（6px 标准外角 + 连续消息内侧 2px 咬合圆角）
                Rectangle {
                    id: cardBox
                    anchors.right: root.isOwn ? parent.right : undefined
                    width: root.resolvedBubbleWidth
                    height: segCol.implicitHeight + 18

                    topLeftRadius: (!root.isOwn && root.groupedWithPrev) ? Theme.radiusGroupedInner : Theme.radiusMd
                    bottomLeftRadius: (!root.isOwn && root.groupedWithNext) ? Theme.radiusGroupedInner : Theme.radiusMd
                    topRightRadius: (root.isOwn && root.groupedWithPrev) ? Theme.radiusGroupedInner : Theme.radiusMd
                    bottomRightRadius: (root.isOwn && root.groupedWithNext) ? Theme.radiusGroupedInner : Theme.radiusMd

                    color: root.isAI ? Theme.aiCardBg : (root.isOwn ? Theme.selfBubbleBg : Theme.otherBubbleBg)
                    border.width: (root.isAI || root.isOwn) ? 1 : (Theme.darkMode ? 1 : 0)
                    border.color: root.isAI ? Theme.aiCardBorder : (root.isOwn ? Theme.selfBubbleBorder : Theme.otherBubbleBorder)

                    ColumnLayout {
                        id: segCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.leftMargin: 13
                        anchors.rightMargin: 13
                        anchors.topMargin: 9
                        spacing: 7

                        Repeater {
                            model: root.segments
                            delegate: Loader {
                                Layout.fillWidth: true
                                property var segData: modelData
                                sourceComponent: segData.type === "code" ? codeComp : textComp
                            }
                        }
                    }
                }
            }

            // 悬停浮现的桌面快捷操作工具组
            Rectangle {
                id: hoverBar
                visible: rowHover.hovered
                z: 10
                x: root.isOwn
                   ? Math.max(12, msgColumn.x + cardBox.x - width - 6)
                   : Math.min(chatRow.width - width - 12, msgColumn.x + cardBox.width - width)
                y: headerRow.visible ? 0 : -12
                width: actionRow.implicitWidth + 8
                height: 24
                radius: Theme.radiusSm
                color: Theme.cardSurface
                border.width: 1
                border.color: Theme.borderHairline

                RowLayout {
                    id: actionRow
                    anchors.centerIn: parent
                    spacing: 2

                    // 复制
                    Rectangle {
                        Layout.preferredWidth: 22; Layout.preferredHeight: 20; radius: 3
                        color: cpHover.hovered ? Theme.hoverSurface : "transparent"
                        LucideIcon {
                            anchors.centerIn: parent; width: 12; height: 12
                            name: root.flashCopied ? "check" : "copy"
                            iconColor: root.flashCopied ? Theme.statusOnline : Theme.textSecondary
                        }
                        MouseArea {
                            id: cpHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.copyRequested(root.currentSelection.length > 0 ? root.currentSelection : root.rawText);
                                root.flashCopied = true;
                                copyFlashTimer.restart();
                            }
                        }
                    }

                    // 引用回复
                    Rectangle {
                        Layout.preferredWidth: 22; Layout.preferredHeight: 20; radius: 3
                        color: qtHover.hovered ? Theme.hoverSurface : "transparent"
                        LucideIcon { anchors.centerIn: parent; width: 12; height: 12; name: "reply"; iconColor: Theme.textSecondary }
                        MouseArea {
                            id: qtHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: root.quoteRequested(root.senderName, root.rawText)
                        }
                    }

                    // 以此向 @AI 追问
                    Rectangle {
                        Layout.preferredWidth: 22; Layout.preferredHeight: 20; radius: 3
                        color: aiHover.hovered ? Theme.hoverSurface : "transparent"
                        LucideIcon { anchors.centerIn: parent; width: 12; height: 12; name: "at"; iconColor: Theme.accent }
                        MouseArea {
                            id: aiHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: root.askAiRequested(root.rawText)
                        }
                    }

                    // 更多（呼出右键上下文菜单）
                    Rectangle {
                        Layout.preferredWidth: 22; Layout.preferredHeight: 20; radius: 3
                        color: mrHover.hovered ? Theme.hoverSurface : "transparent"
                        LucideIcon { anchors.centerIn: parent; width: 12; height: 12; name: "more"; iconColor: Theme.textSecondary }
                        MouseArea {
                            id: mrHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                var pt = hoverBar.mapToItem(null, 0, hoverBar.height + 2);
                                root.contextMenuRequested(pt.x, pt.y, root.rawText, root.currentSelection, root.senderName);
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: textComp
        TextEdit {
            width: parent ? parent.width : 200
            readOnly: true
            text: segData ? segData.content : ""
            textFormat: TextEdit.PlainText
            wrapMode: TextEdit.Wrap
            font.family: Theme.fontUI
            font.pixelSize: Theme.textBase
            color: Theme.textPrimary
            selectionColor: Theme.textSelection
            selectedTextColor: Theme.textPrimary
            selectByMouse: true
            selectByKeyboard: true
            onSelectedTextChanged: root.currentSelection = selectedText
        }
    }

    Component {
        id: codeComp
        CodeBlockItem {
            width: parent ? parent.width : 240
            language: segData ? segData.lang : "Code"
            codeText: segData ? segData.content : ""
            onCopyCode: function(code) { root.copyRequested(code); }
        }
    }
}
