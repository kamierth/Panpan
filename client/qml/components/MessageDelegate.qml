import QtQuick
import "ChatMarkdown.js" as Markdown
import QtQuick.Layouts
import "../theme"

// 消息行支持拖选文本，右键打开操作菜单。
Item {
    id: root
    width: ListView.view ? ListView.view.width : 640
    height: innerLoader.height + topGap

    required property int index
    property var quote: null
    property var attachment: null
    signal retrieve(bool show)
    property string photo: ""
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
    signal contextMenuRequested(real sceneX, real sceneY, string raw, string selected, string sender)

    readonly property bool isDivider: msgKind === "time" || msgKind === "system"
    readonly property bool isAI: msgKind === "ai"
    readonly property int topGap: index === 0 ? 4 : (groupedWithPrev ? Theme.msgGroupGap : Theme.msgClusterGap)

    property string currentSelection: ""

    property bool editableRecall:false
    signal reedit()
    property bool streaming: false
    readonly property bool markdown: isAI && !attachment
    readonly property var parts: markdown ? Markdown.blocks(rawText, streaming) : segments
    readonly property bool hasCodeSegment: parts?.some(part=>part.type==="code") || false
    readonly property int maxBubbleWidth: Math.max(100,Math.min(root.width-84,
        isAI || hasCodeSegment ? Math.min(640,root.width*0.82) : Math.min(520,root.width*0.68)))

    // Measure natural single-line width for crisp shrink-wrapping
    TextMetrics {
        id: singleLineMetrics
        font.family: Theme.fontUI
        font.pixelSize: Theme.textBase
        text: root.attachment ? "点击另存为附件 "+root.rawText : root.rawText.indexOf("\n") >= 0 ? root.rawText.slice(0, root.rawText.indexOf("\n")) : root.rawText
    }

    readonly property bool isMultiLineOrCode: !!quote || hasCodeSegment || root.rawText.indexOf("\n") >= 0
                                              || (singleLineMetrics.advanceWidth + 28 > maxBubbleWidth)

    readonly property bool picture: !!attachment?.image
    readonly property int resolvedBubbleWidth: picture ? Math.min(282,maxBubbleWidth) : isMultiLineOrCode
                                               ? maxBubbleWidth
                                               : Math.max(44, Math.min(maxBubbleWidth, Math.ceil(singleLineMetrics.advanceWidth) + 28))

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

            Row {
                visible: root.msgKind === "system"
                anchors.centerIn: parent
                spacing:8
                Text {
                    text:root.rawText;color:Theme.textMuted
                    font.family:Theme.fontUI;font.pixelSize:12;textFormat:Text.PlainText
                    width:Math.min(implicitWidth,Math.max(90,root.width-112));elide:Text.ElideRight
                }
                Text {
                    visible:root.editableRecall;text:"重新编辑";color:Theme.accent;font.pixelSize:12
                    font.family:Theme.fontUI
                    MouseArea {anchors.fill:parent;cursorShape:Qt.PointingHandCursor;onClicked:root.reedit()}
                }
            }
        }

        // ── B. 正常聊天消息（他人 / 自己 / AI 角色） ──
        Item {
            id: chatRow
            visible: !root.isDivider
            width: parent.width
            height: Math.max(msgColumn.height, root.groupedWithPrev ? 0 : 36)

            // 左侧头像（他人或 AI 角色，连续发言后续行隐藏头像但保留对齐轴线）
            AvatarItem {
                visible: !root.groupedWithPrev
                x: root.isOwn ? parent.width - 54 : 18
                width: 36; height: 36; circle: true
                source: root.photo
                fallbackText: root.senderAvatar
                maskColor: Theme.contentSurface
            }
            Column {
                id: msgColumn
                x: root.isOwn ? (parent.width - 65 - width) : 65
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
                        text: "AI"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }

                    // @角色 提问目标指示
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
                    // Right-click handler that doesn't interfere with left-click drag text selection
                    TapHandler {
                        acceptedButtons: Qt.RightButton
                        onTapped: function(eventPoint) {
                            if (root.isDivider)
                                return;
                            var pt = cardBox.mapToItem(null, eventPoint.position.x, eventPoint.position.y);
                            root.contextMenuRequested(pt.x, pt.y, root.rawText, root.currentSelection, root.senderName);
                        }
                    }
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

                        Rectangle {
                            visible:!!root.quote
                            Layout.fillWidth:true;implicitHeight:32;radius:6
                            color:Theme.subtleSurface
                            Rectangle {width:3;height:parent.height;radius:1;color:Theme.accent}
                            Text {
                                anchors.fill:parent;anchors.leftMargin:10;anchors.rightMargin:6
                                text:root.quote?(root.quote.name+" · "+(root.quote.image?"[图片]":root.quote.text.replace(/\s+/g," "))):""
                                textFormat:Text.PlainText;verticalAlignment:Text.AlignVCenter;elide:Text.ElideRight
                                color:Theme.textSecondary;font.family:Theme.fontUI;font.pixelSize:12
                            }
                            TapHandler {enabled:!!root.quote?.image && !!root.quote?.fid;onTapped:wire.preview(root.quote)}
                        }
                        Item {
                            id: photoView
                            visible: root.picture
                            Layout.fillWidth: true
                            Layout.preferredHeight: 184
                            property string fid: root.picture ? String(root.attachment.fid) : ""
                            property bool failed: false
                            function load(){
                                failed=false
                                thumb.source=fid && !demoMode && wire.connected ? wire.thumbnail(root.attachment) : ""
                            }
                            onFidChanged: Qt.callLater(load)
                            Connections {
                                target: photoView.fid && !demoMode ? wire : null
                                ignoreUnknownSignals:true
                                function onThumbnailReady(id,src){
                                    if(id!==photoView.fid)return
                                    thumb.source=src
                                    photoView.failed=!src
                                }
                                function onConnectedChanged(){if(wire.connected)photoView.load()}
                            }
                            Image {
                                id:thumb;objectName:"inlineImage";anchors.fill:parent;fillMode:Image.PreserveAspectFit
                                cache:false;asynchronous:true
                            }
                            Text {
                                anchors.centerIn:parent;visible:thumb.status!==Image.Ready
                                color:Theme.textSecondary
                                text:photoView.failed||thumb.status===Image.Error?"点击查看原图":"图片加载中…"
                            }
                            TapHandler {onTapped:root.retrieve(true)}
                        }
                        Row {
                            visible: !!root.attachment && !root.picture
                            spacing: 14
                            Text {text:"另存为";color:Theme.accent;TapHandler{onTapped:root.retrieve(false)}}
                        }
                        TextEdit {
                            visible: !root.picture && !root.markdown && !root.hasCodeSegment
                            Layout.fillWidth: true
                            readOnly: true
                            text: root.rawText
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
                        Repeater {
                            // Keep previous paragraphs and code editors alive between deltas.
                            model: root.markdown || root.hasCodeSegment ? root.parts.length : 0
                            delegate: Loader {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                required property int index
                                readonly property var segData: root.parts[index] || {}
                                readonly property string bodyText: segData.content || ""
                                sourceComponent: segData.type === "code" ? codeComp : textComp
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
            readonly property bool formatted: segData?.type === "markdown"
            textFormat: formatted ? TextEdit.MarkdownText : TextEdit.PlainText
            text: formatted ? Markdown.safeText(bodyText) : bodyText
            readonly property color linkTint: Theme.accent
            function updateLinks() {
                if (formatted && typeof markdownStyle !== "undefined")
                    markdownStyle.tintLinks(textDocument,linkTint)
            }
            Component.onCompleted: updateLinks()
            onTextChanged: Qt.callLater(updateLinks)
            onLinkTintChanged: Qt.callLater(updateLinks)
            onLinkActivated: link=>{if (/^https?:\/\//i.test(link)) Qt.openUrlExternally(link)}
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
            codeText: bodyText
            onSelectionChanged: value=>root.currentSelection=value
            onCopyCode: function(code) { root.copyRequested(code); }
        }
    }
}

