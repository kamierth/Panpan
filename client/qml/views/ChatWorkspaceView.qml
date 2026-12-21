import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"
import "../components"

Rectangle {
    id: root
    required property var backend
    required property var store
    property var current: store.activeSession
    property bool group: current && current.chatType === "group"
    property string panel: ""
    property string draftAvatar: ""
    property string warning: ""
    property string selectedText: ""
    property string selectedAuthor: ""
    signal openRoleManagerRequested(string roleId)
    signal openSettingsRequested()
    color: Theme.contentSurface
    function activateRoleInComposer(r) { composer.setTargetRole(r) }
    function openLeftTab(t) { if(t==="roles") panel="roles"; else panel="" }
    function openMentionPreview() { composer.openMentionMenu() }
    function resetPreview() {composer.dismissPicker();composer.activeRole=null}
    function editProfile() {
        nickname.text=store.currentUserName; bio.text=store.currentUserBio
        draftAvatar=store.currentUserAvatar; warning=""; panel="me"
    }
    function photo(s) {
        if(!s) return ""
        if(s.chatType==="private") return s.avatarUrl
        return Qt.resolvedUrl("../assets/avatars/room_0"+(Number(s.targetId)%2===1?1:2)+".png")
    }
    function choose(sid) { store.selectSession(sid); panel=""; search.clear() }
    onPanelChanged: { warning=""; lookup.clear(); composer.dismissPicker() }
    component LabelText: Text {
        font.family: Theme.fontUI; font.pixelSize: 14; color: Theme.textPrimary
        textFormat: Text.PlainText; elide: Text.ElideRight; verticalAlignment: Text.AlignVCenter
    }
    component Tool: ToolButton {
        id: t
        property string glyph
        property string hint
        implicitWidth: 34; implicitHeight: 34; hoverEnabled: true
        ToolTip.visible: hovered; ToolTip.text: hint; ToolTip.delay: 400
        Accessible.name: hint
        background: Rectangle { radius: 9; color: t.hovered ? Theme.hoverSurface : "transparent" }
        contentItem: Item { LucideIcon { anchors.centerIn:parent; width:20;height:20; name:t.glyph; iconColor: t.hovered?Theme.accent:Theme.textSecondary } }
    }
    component Field: TextField {
        Layout.fillWidth:true; implicitHeight:38; leftPadding:12; rightPadding:10
        color:Theme.textPrimary; placeholderTextColor:Theme.textSecondary; font.family:Theme.fontUI
        background:Rectangle { radius:10;color:Theme.subtleSurface;border.color:parent.activeFocus?Theme.accent:"transparent" }
    }
    component Action: Button {
        id: act
        property bool secondary: false
        property bool danger: false
        Layout.fillWidth:true; implicitHeight:38
        background: Rectangle {radius:9; color:act.secondary?(act.hovered?Theme.hoverSurface:"transparent"):(act.hovered?Theme.accentHover:Theme.accent)}
        contentItem:LabelText {text:act.text;horizontalAlignment:Text.AlignHCenter;color:act.danger?Theme.statusDanger:act.secondary?Theme.textPrimary:"white"}
    }
    RowLayout {
        anchors.fill:parent; spacing:0
        Rectangle {
            Layout.fillHeight:true; Layout.preferredWidth: root.width<830 ? 222 : 286
            color:Theme.sidebarSurface
            ColumnLayout {
                anchors.fill:parent; spacing:0
                RowLayout {
                    Layout.fillWidth:true; Layout.margins:12;spacing:7
                    Tool {glyph:"menu";hint:"我的";onClicked:root.editProfile()}
                    Field {id:search;placeholderText:"搜索会话";implicitHeight:34}
                    Tool {glyph:"plus";hint:"找人、加群或建群";onClicked:root.panel="find"}
                }
                ListView {
                    Layout.fillHeight:true;Layout.fillWidth:true;Layout.leftMargin:8;Layout.rightMargin:8;clip:true;spacing:2
                    model:store.sessions
                    delegate:ItemDelegate {
                        id:entry
                        required property var modelData
                        readonly property var s:modelData
                        width:ListView.view.width; height:visible?70:0
                        visible:(s.title+" "+s.targetId).toLowerCase().includes(search.text.trim().toLowerCase())
                        onClicked:root.choose(s.sessionId)
                        background: Rectangle {radius:12;color:entry.s.sessionId===store.activeSessionId?Theme.activeSurface:entry.hovered?Theme.hoverSurface:"transparent"}
                        contentItem:RowLayout {
                            spacing:11
                            AvatarItem { Layout.preferredWidth:44;Layout.preferredHeight:44;circle:true;source:root.photo(entry.s);maskColor:entry.s.sessionId===store.activeSessionId?Theme.activeSurface:entry.hovered?Theme.hoverSurface:Theme.sidebarSurface;fallbackText:entry.s.avatarFallback }
                            ColumnLayout {
                                Layout.fillWidth:true;spacing:5
                                RowLayout {
                                    LabelText { Layout.fillWidth:true; text:entry.s.title;font.weight:Font.DemiBold }
                                    LabelText { text:entry.s.lastTime||"";font.pixelSize:11;color:Theme.textSecondary }
                                }
                                RowLayout {
                                    LabelText {Layout.fillWidth:true;text:(entry.s.lastPreview||"暂无消息").split("\n")[0];font.pixelSize:12;color:Theme.textSecondary}
                                    Rectangle {visible:entry.s.unread>0;implicitWidth:18;implicitHeight:18;radius:9;color:Theme.accent
                                        LabelText {anchors.centerIn:parent;color:"white";font.pixelSize:11;text:entry.s.unread||""} }
                                }
                            }
                        }
                    }
                }
                Rectangle {Layout.fillWidth:true;height:1;color:Theme.borderSubtle}
                RowLayout {
                    Layout.margins:14;spacing:10
                    AvatarItem {source:store.currentUserAvatar;circle:true;maskColor:Theme.sidebarSurface
                        TapHandler {onTapped:root.editProfile()} }
                    ColumnLayout {
                        spacing:2;Layout.fillWidth:true
                        LabelText {text:store.currentUserName;Layout.fillWidth:true;font.weight:Font.DemiBold}
                        LabelText {text:store.currentUserId;font.pixelSize:12;color:Theme.textSecondary}
                        TapHandler {onTapped:root.editProfile()}
                    }
                    Tool {glyph:"at";hint:"AI 角色";onClicked:root.openRoleManagerRequested("")}
                    Tool {glyph:"settings";hint:"设置";onClicked:root.openSettingsRequested()}
                }
            }
        }
        Rectangle {width:1;Layout.fillHeight:true;color:Theme.borderSubtle}
        ColumnLayout {
            Layout.fillHeight:true;Layout.fillWidth:true;spacing:0
            Rectangle {
                Layout.fillWidth:true;implicitHeight:64;color:Theme.headerSurface
                RowLayout {
                    anchors.fill:parent;anchors.leftMargin:22;anchors.rightMargin:16;spacing:10
                    ColumnLayout {
                        Layout.fillWidth:true;spacing:3
                        LabelText {text:current?current.title:"轻聊";font.pixelSize:16;font.weight:Font.DemiBold;Layout.fillWidth:true}
                        LabelText {text:current?(root.group?current.subtitle:("个人号码 "+current.targetId+(current.online?"  ·  在线":""))):"选择或创建会话";font.pixelSize:12;color:Theme.textSecondary;Layout.fillWidth:true}
                        TapHandler {onTapped:root.panel="info"}
                    }
                    LabelText {text:"本地预览";color:Theme.textMuted;font.pixelSize:11}
                    Tool {glyph:root.group?"users":"info";hint:"会话详情";onClicked:root.panel="info"}
                }
                Rectangle {width:parent.width;height:1;anchors.bottom:parent.bottom;color:Theme.borderSubtle}
            }
            ListView {
                id:timeline
                Layout.fillWidth:true;Layout.fillHeight:true;clip:true;topMargin:12;bottomMargin:12
                model:store.activeMessages
                onModelChanged:Qt.callLater(positionViewAtEnd)
                onHeightChanged:Qt.callLater(positionViewAtEnd)
                ScrollBar.vertical:ScrollBar {}
                delegate:Item {
                    id:line
                    required property var modelData
                    required property int index
                    width:ListView.view.width;height:bubble.height
                    MessageDelegate {
                        id:bubble;width:parent.width;index:line.index
                        msgId:modelData.msgId;msgKind:modelData.msgKind;senderName:modelData.senderName
                        senderAvatar:modelData.senderAvatar;photo:modelData.senderAvatarUrl;senderColor:modelData.senderColor
                        targetRole:modelData.targetRole;msgTime:modelData.msgTime;rawText:modelData.rawText
                        segments:modelData.segments;isOwn:modelData.isOwn
                        groupedWithPrev:modelData.groupedWithPrev;groupedWithNext:modelData.groupedWithNext
                        onCopyRequested:txt=>backend.copyToClipboard(txt)
                        onQuoteRequested:(sender,txt)=>composer.insertQuote(sender,txt)
                        onAskAiRequested:txt=>composer.insertAiFollowup(txt)
                        onContextMenuRequested:(x,y,raw,selection,author)=>{
                            root.selectedText=selection||raw;root.selectedAuthor=author;actions.popup()
                        }
                    }
                }
                LabelText {anchors.centerIn:parent;visible:!timeline.count;text:"还没有消息";color:Theme.textSecondary}
            }
            LabelText {visible:store.aiThinking;Layout.leftMargin:22;text:store.aiThinkingRole+" 正在回复…";color:Theme.accent}
            ComposerBar {
                id:composer;roles:backend.roles;connected:!!current && backend.connectionState==="connected"
                sessionKey:store.currentUserId+"/"+store.activeSessionId
                onManageRolesRequested:root.openRoleManagerRequested("")
                onSendMessageRequested:(txt,role)=>{store.sendMessage(txt,role);Qt.callLater(timeline.positionViewAtEnd)}
            }
        }
    }
    Menu {
        id:actions
        MenuItem {text:"复制";onTriggered:backend.copyToClipboard(root.selectedText)}
        MenuItem {text:"引用";onTriggered:composer.insertQuote(root.selectedAuthor,root.selectedText)}
        MenuItem {text:"询问 AI";onTriggered:composer.insertAiFollowup(root.selectedText)}
    }

    Rectangle {
        anchors.fill:parent;visible:panel!=="";color:"#380D233A"
        MouseArea {anchors.fill:parent;onClicked:root.panel=""}
        Rectangle {
            width:324;height:parent.height; x:panel==="info"?parent.width-width:0;color:Theme.sidebarSurface
            MouseArea {anchors.fill:parent}
            ColumnLayout {
                anchors.fill:parent;anchors.margins:20;spacing:14
                RowLayout {
                    LabelText {text:panel==="me"?"我的":panel==="info"?(root.group?"群聊资料":"个人资料"):panel==="roles"?"AI 角色":"新会话";font.pixelSize:18;font.bold:true;Layout.fillWidth:true}
                    Tool {glyph:"close";hint:"关闭";onClicked:root.panel=""}
                }
                ColumnLayout {
                    visible:panel==="me";spacing:12
                    AvatarItem {Layout.alignment:Qt.AlignHCenter;implicitWidth:80;implicitHeight:80;circle:true;source:draftAvatar;maskColor:Theme.sidebarSurface}
                    LabelText {Layout.alignment:Qt.AlignHCenter;text:"个人号码  "+store.currentUserId;color:Theme.textSecondary}
                    Row {
                        spacing:8
                        Repeater {
                            model:Theme.defaultUserAvatars
                            AvatarItem {width:38;height:38;source:modelData;maskColor:Theme.sidebarSurface;circle:true
                                borderColor:draftAvatar===source?Theme.accent:"transparent";borderWidth:2
                                TapHandler {onTapped:root.draftAvatar=parent.source}
                            }
                        }
                    }
                    Field {id:nickname;placeholderText:"昵称";maximumLength:24}
                    Field {id:bio;placeholderText:"个性签名"}
                    Action {text:"保存资料";onClicked:{let r=store.updateMyProfile(nickname.text,draftAvatar,bio.text);if(r.ok) root.panel="";else warning=r.error}}
                    Action {secondary:true;text:"设置";onClicked:{root.panel="";root.openSettingsRequested()}}
                    Action {secondary:true;danger:true;text:"退出登录";onClicked:{root.panel="";store.logout()}}
                }
                ColumnLayout {
                    visible:panel==="find"
                    RowLayout {
                        Repeater {model:["找人","找群","建群"]
                            Button {text:modelData;Layout.fillWidth:true;highlighted:lookup.mode===index;onClicked:{lookup.mode=index;lookup.clear();warning="";lookup.forceActiveFocus()}}
                        }
                    }
                    Field {
                        id:lookup;property int mode:0
                        placeholderText:["输入个人号码","输入群号","输入新群名称"][mode]
                        onTextChanged:warning=""
                        onAccepted:confirm.clicked()
                    }
                    LabelText {
                        Layout.fillWidth:true;color:Theme.textSecondary
                        text:lookup.mode===2?"群号将自动分配":lookup.mode===0?(store.getUserById(lookup.text)?.name||""):(store.getGroupById(lookup.text)?.name||"")
                    }
                    Action {
                        id:confirm;text:["发起私聊","加入群聊","创建群聊"][lookup.mode]
                        onClicked:{
                            if(!lookup.mode){ if(store.openPrivateChat(lookup.text))root.panel="";else warning="请检查个人号码，不能选择自己" }
                            else { let r=lookup.mode===1?store.joinGroupByNumber(lookup.text):store.createGroup(lookup.text,"",[]);if(r.ok)root.panel="";else warning=r.error }
                        }
                    }
                }
                LabelText {visible:warning!=="";text:warning;Layout.fillWidth:true;color:Theme.statusDanger}
                ColumnLayout {
                    visible:panel==="info" && !!current
                    AvatarItem {source:root.photo(current);Layout.alignment:Qt.AlignHCenter;implicitWidth:68;implicitHeight:68;circle:true;maskColor:Theme.sidebarSurface}
                    LabelText {text:current?.title||"";Layout.alignment:Qt.AlignHCenter;font.pixelSize:17}
                    LabelText {text:current?.subtitle||"";Layout.fillWidth:true;horizontalAlignment:Text.AlignHCenter;color:Theme.textSecondary}
                    LabelText {text:current?.notice||"";visible:root.group;Layout.fillWidth:true;wrapMode:Text.Wrap}
                }
                ListView {
                    Layout.fillHeight:true;Layout.fillWidth:true;clip:true
                    model:panel==="info"&&root.group?store.activeGroupMembers:panel==="roles"?backend.roles:[]
                    delegate:ItemDelegate {
                        width:ListView.view.width;height:50
                        contentItem:RowLayout {
                            AvatarItem {source:modelData.avatarUrl||"";fallbackText:modelData.name.slice(0,1);circle:true;maskColor:Theme.sidebarSurface}
                            LabelText {text:modelData.name;Layout.fillWidth:true}
                            LabelText {text:modelData.userId||"";font.pixelSize:12;color:Theme.textSecondary}
                        }
                        onClicked:{
                            if(panel==="roles"){composer.setTargetRole(modelData);root.panel=""}
                            else if(modelData.isSelf)root.editProfile()
                            else if(store.openPrivateChat(modelData.userId))root.panel=""
                        }
                    }
                }
            }
        }
    }
    Shortcut {sequence:"Escape";enabled:root.panel!=="";onActivated:root.panel=""}
}



