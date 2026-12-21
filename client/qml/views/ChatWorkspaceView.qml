import QtQuick.Dialogs as Files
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
    property bool group: !!current && current.chatType === "group"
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
        nickname.text=store.currentUserName;
        draftAvatar=store.currentUserAvatar; warning=""; panel="me"
    }
    function photo(s) {
        if(!s) return ""
        if(s.chatType==="private") return s.avatarUrl
        return ""
    }
    function choose(sid) { store.selectSession(sid); panel=""; search.clear() }
    onPanelChanged: { warning=""; composer.dismissPicker() }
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
                    Field {id:search;placeholderText:"搜索会话、个人号或群号";implicitHeight:34;onAccepted:if(root.numberQuery) root.lookupNumber(false)}
                    Tool {glyph:"plus";hint:"创建群聊";onClicked:{groupName.clear();root.panel="create"}}
                }
                ColumnLayout {
                    visible:root.numberQuery
                    Layout.fillWidth:true;Layout.leftMargin:14;Layout.rightMargin:14
                    Repeater {
                        model:["按个人号码查找","按群号查找"]
                        ItemDelegate {
                            Layout.fillWidth:true
                            contentItem: RowLayout {
                                LucideIcon {name:index?"users":"user";iconColor:Theme.accent}
                                LabelText {text:modelData+" "+search.text.trim();color:Theme.accent;Layout.fillWidth:true;font.pixelSize:12}
                            }
                            onClicked:root.lookupNumber(index===1)
                        }
                    }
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
                            AvatarItem { Layout.preferredWidth:44;Layout.preferredHeight:44;circle:true;source:root.photo(entry.s);isGroup:entry.s.chatType==="group";fallbackColor:entry.s.avatarColor||"#548ED4";maskColor:entry.s.sessionId===store.activeSessionId?Theme.activeSurface:entry.hovered?Theme.hoverSurface:Theme.sidebarSurface;fallbackText:entry.s.avatarFallback }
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
                        LabelText {text:current?(root.group?(store.activeGroupMembers.length+" 位成员"+(root.botList.length?" · "+root.botList.length+" 个 AI":"")):"私聊"):"选择或创建会话";font.pixelSize:12;color:Theme.textSecondary;Layout.fillWidth:true}
                        TapHandler {onTapped:root.details()}
                    }

                    Tool {visible:!!current;glyph:root.group?"users":"info";hint:"会话详情";onClicked:root.details()}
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
                        attachment:modelData.file||null
                        onRetrieve:show=>{if(show)wire.preview(attachment);else{saveFile.attachment=attachment;saveFile.open()}}
                        msgId:modelData.msgId;msgKind:modelData.msgKind;senderName:modelData.senderName
                        senderAvatar:modelData.senderAvatar;photo:modelData.senderAvatarUrl;senderColor:modelData.senderColor
                        targetRole:modelData.targetRole;msgTime:modelData.msgTime;rawText:modelData.rawText
                        segments:modelData.segments;isOwn:modelData.isOwn
                        groupedWithPrev:modelData.groupedWithPrev;groupedWithNext:modelData.groupedWithNext
                        onCopyRequested:txt=>backend.copyToClipboard(txt)
                        onContextMenuRequested:(x,y,raw,selection,author)=>{
                            root.selectedText=selection||raw;root.selectedAuthor=author;actions.popup()
                        }
                    }
                }
                LabelText {anchors.centerIn:parent;visible:!timeline.count;text:current?"还没有消息":"搜索个人号码开始私聊，或点 ＋ 创建群聊";color:Theme.textSecondary}
            }
            LabelText {visible:store.aiThinking;Layout.leftMargin:22;text:store.aiThinkingRole+" 正在回复…";color:Theme.accent}
            ComposerBar {
                id:composer;visible:!!current;roles:root.botList;connected:!!current && (demoMode || wire.connected)
                onAttach:picture=>root.pick(picture?"picture":"file")
                sessionKey:store.currentUserId+"/"+store.activeSessionId
                onManageRolesRequested:root.details()
                onSendMessageRequested:(txt,role)=>{store.sendMessage(txt,role);Qt.callLater(timeline.positionViewAtEnd)}
            }
        }
    }
    Menu {
        id:actions
        MenuItem {text:"复制";onTriggered:backend.copyToClipboard(root.selectedText)}
        MenuItem {text:"引用";onTriggered:composer.insertQuote(root.selectedAuthor,root.selectedText)}
        MenuItem {visible:root.botList.length>0;text:"询问 AI";onTriggered:composer.insertAiFollowup(root.selectedText)}
    }

    property bool numberQuery: /^[0-9]+$/.test(search.text.trim())
    property var botList: !root.group?[]:demoMode?backend.roles.map(r=>Object.assign({},r,{isBot:true,avatarUrl:Theme.defaultPhoto})):store.bots
    property bool owner: group && current.ownerId===store.currentUserId
    property var person: null
    property string previousPanel: ""
    property string pickerType: ""
    property string botAvatar: Theme.defaultPhoto
    property string errorText: demoMode?"":(store.notice||store.transfer)
    property bool selfProfile: !!person && person.userId===store.currentUserId
    function details(){
        if(!current)return
        if(group){panel="info";if(!demoMode)store.refreshGroup()}
        else lookupPerson(current.targetId)
    }
    function lookupPerson(uid){
        if(uid===store.currentUserId){editProfile();return}
        if(demoMode){
            let u=store.getUserById(uid)
            if(u)openPerson(u,"");else warning="未找到该用户"
        }else store.showUser(uid)
    }
    function openPerson(u,back){person=u;previousPanel=back;panel="person"}
    property var foundGroup: null
    function lookupNumber(isGroup){
        let id=search.text.trim()
        if(!isGroup){lookupPerson(id);return}
        if(store.sessions.some(s=>s.sessionId==="group_"+id)){choose("group_"+id);details();return}
        if(demoMode){
            let g=store.getGroupById(id)
            if(!g){warning="群号不存在";return}
            foundGroup={gid:id,name:g.name};panel="found"
        }else store.req("findGroup",{gid:id},d=>{if(search.text.trim()===id){foundGroup=d;panel="found"}})
    }
    function joinFound(){
        let id=foundGroup.gid
        if(demoMode){let r=store.joinGroupByNumber(id);if(!r.ok)warning=r.error;else{search.clear();panel=""}}
        else store.req("join",{gid:id},d=>store.add(d.group,true))
    }
    function pick(kind){
        if(demoMode && (kind==="picture"||kind==="file")){warning="登录后即可发送附件";return}
        pickerType=kind
        picker.nameFilters=kind==="file"?["全部文件 (*)"]:["图片 (*.png *.jpg *.jpeg *.webp)"]
        picker.open()
    }
    Connections {
        target:demoMode?null:wire
        function onPreviewReady(url){imageView.source=url;lightbox.open()}
    }
    Connections {
        target:demoMode?null:store
        function onContact(person){root.openPerson(person,"")}
        function onEntered(){root.panel="";search.clear()}
        function onAuthenticatedChanged(){root.panel="";search.clear();composer.drafts={};root.person=null}
    }
    Files.FileDialog {
        id:picker
        onAccepted:{
            if(pickerType==="me"||pickerType==="bot"){
                let src=wire.avatar(selectedFile)
                if(src){if(pickerType==="me")draftAvatar=src;else botAvatar=src}
                else warning="请重新选择有效图片"
            }else if(current)wire.upload(selectedFile,root.group?"group":"dm",current.targetId,pickerType==="picture")
        }
    }
    Files.FileDialog {
        id:saveFile
        property var attachment
        defaultSuffix:attachment && attachment.name.includes(".") ? attachment.name.split(".").pop() : ""
        fileMode:Files.FileDialog.SaveFile
        title:"文件另存为"
        onAccepted:wire.download(attachment,selectedFile)
    }
    Popup {
        id:lightbox;parent:Overlay.overlay;anchors.centerIn:parent;modal:true
        width:root.width*0.84;height:root.height*0.85
        background:Rectangle {radius:14;color:Theme.cardSurface}
        Image {id:imageView;anchors.fill:parent;fillMode:Image.PreserveAspectFit;autoTransform:true;sourceSize:Qt.size(1600,1200)}
        Tool {anchors.right:parent.right;glyph:"close";hint:"关闭";onClicked:lightbox.close()}
    }
    Rectangle {
        anchors.fill:parent;visible:panel!=="";color:"#330D233A"
        MouseArea {anchors.fill:parent;onClicked:root.panel=""}
        Rectangle {
            width:332;height:parent.height;x:panel==="info"||panel==="person"||panel==="bot"?parent.width-width:0;color:Theme.sidebarSurface
            MouseArea {anchors.fill:parent}
            ColumnLayout {
                anchors.fill:parent;anchors.margins:20;spacing:14
                RowLayout {
                    LabelText {text:panel==="me"?"我的":(panel==="info"||panel==="found")?"群聊资料":panel==="person"?(person?.isBot?"AI 资料":"个人资料"):panel==="bot"?"添加群 AI":"创建群聊";font.pixelSize:18;font.bold:true;Layout.fillWidth:true}
                    Tool {glyph:"close";hint:"关闭";onClicked:root.panel=""}
                }
                ColumnLayout {
                    visible:panel==="me";spacing:13
                    AvatarItem {Layout.alignment:Qt.AlignHCenter;implicitWidth:76;implicitHeight:76;circle:true;source:draftAvatar;maskColor:Theme.sidebarSurface;TapHandler{onTapped:root.pick("me")}}
                    LabelText {Layout.alignment:Qt.AlignHCenter;text:"个人号码  "+store.currentUserId;color:Theme.textSecondary}
                    Action {secondary:true;text:"选择本机头像";onClicked:root.pick("me")}
                    Field {id:nickname;placeholderText:"昵称";maximumLength:24}
                    Action {text:"保存资料";onClicked:{
                        if(demoMode){let r=store.updateMyProfile(nickname.text,draftAvatar,store.currentUserBio);if(r.ok)panel="";else warning=r.error}
                        else store.req("profile",{name:nickname.text.trim(),avatar:draftAvatar.startsWith("data:")?draftAvatar:"default"},d=>{
                            store.currentUserName=d.user.name;store.currentUserAvatar=store.avatar(d.user.avatar);store.refreshGroup();panel="";store.notice="个人资料已更新"
                        })
                    }}
                    Action {secondary:true;text:"恢复默认头像";onClicked:draftAvatar=Theme.defaultPhoto}
                    Action {secondary:true;text:"设置";onClicked:{root.panel="";root.openSettingsRequested()}}
                    Action {secondary:true;danger:true;text:"退出登录";onClicked:{root.panel="";store.logout()}}
                }
                ColumnLayout {
                    visible:panel==="found";spacing:12
                    LabelText {text:foundGroup?.name||"";font.pixelSize:18;Layout.fillWidth:true}
                    LabelText {text:"群号  "+(foundGroup?.gid||"");color:Theme.textSecondary}
                    Action {text:"加入群聊";onClicked:root.joinFound()}
                }
                ColumnLayout {
                    visible:panel==="create"
                    Field {id:groupName;placeholderText:"输入群名称";maximumLength:24;onAccepted:createButton.clicked()}
                    Action {id:createButton;text:"创建群聊";onClicked:{
                        if(demoMode){let r=store.createGroup(groupName.text,"",[]);if(r.ok)root.panel="";else warning=r.error}
                        else store.req("create",{name:groupName.text.trim()},d=>{store.add(d.group,true);store.notice="群聊已创建"})
                    }}
                }
                ColumnLayout {
                    visible:panel==="person"&&!!person;spacing:12
                    AvatarItem {source:person?.avatarUrl||"";Layout.alignment:Qt.AlignHCenter;implicitWidth:78;implicitHeight:78;circle:true;maskColor:Theme.sidebarSurface}
                    LabelText {text:person?.name||"";Layout.alignment:Qt.AlignHCenter;font.pixelSize:18}
                    LabelText {text:person?.isBot?"群聊 AI · 输入 @ 呼叫":"个人号码  "+(person?.userId||"");Layout.alignment:Qt.AlignHCenter;color:Theme.textSecondary}
                    Action {visible:!person?.isBot;text:selfProfile?"编辑资料":"发起私聊";onClicked:{if(selfProfile)root.editProfile();else if(store.openPrivateChat(person.userId)){panel="";search.clear()}}}
                    Action {visible:!!person?.isBot;text:"在群里提问";onClicked:{composer.setTargetRole(person);panel=""}}
                    Action {visible:!!person?.isBot && root.owner && !demoMode;secondary:true;danger:true;text:"从群里移除";onClicked:{store.changeBot("removeBot",{bid:person.id});panel="info"}}
                    Action {visible:previousPanel!=="";text:"返回群资料";secondary:true;onClicked:panel=previousPanel}
                }
                ColumnLayout {
                    visible:panel==="info" && !!current
                    LabelText {text:current?.title||"";font.pixelSize:18;font.bold:true}
                    RowLayout {
                        LabelText {text:"群号  "+(current?.targetId||"");color:Theme.textSecondary;Layout.fillWidth:true}
                        Tool {glyph:"copy";hint:"复制群号";onClicked:backend.copyToClipboard(current.targetId)}
                    }
                    RowLayout {
                        LabelText {text:"群成员 "+store.activeGroupMembers.length+"   ·   AI "+botList.length;Layout.fillWidth:true}
                        Button {visible:owner;text:"＋ 添加 AI";flat:true;palette.buttonText:Theme.accent;onClicked:{botName.clear();prompt.clear();botAvatar=Theme.defaultPhoto;panel="bot"}}
                    }
                }
                ColumnLayout {
                    visible:panel==="bot";spacing:12
                    AvatarItem {Layout.alignment:Qt.AlignHCenter;implicitWidth:64;implicitHeight:64;circle:true;source:botAvatar;maskColor:Theme.sidebarSurface;TapHandler{onTapped:root.pick("bot")}}
                    Action {text:"选择 AI 头像";secondary:true;onClicked:root.pick("bot")}
                    Field {id:botName;maximumLength:24;placeholderText:"名字，例如 小悠"}
                    TextArea {id:prompt;Layout.fillWidth:true;Layout.preferredHeight:130;wrapMode:TextEdit.Wrap;placeholderText:"设定它的性格与说话方式";color:Theme.textPrimary;placeholderTextColor:Theme.textSecondary;background:Rectangle{radius:10;color:Theme.subtleSurface}}
                    LabelText {text:"提问时，问题和角色设定会发送给 DeepSeek，回答全群可见。";wrapMode:Text.Wrap;Layout.fillWidth:true;font.pixelSize:12;color:Theme.textSecondary}
                    Action {text:"添加到群聊";onClicked:{
                        if(!botName.text.trim()||!prompt.text.trim()){warning="请填写名字与设定";return}
                        if(demoMode){warning="请在联网模式添加";return}
                        let gid=current.targetId
                        store.req("addBot",{gid,name:botName.text.trim(),prompt:prompt.text.trim(),avatar:botAvatar.startsWith("data:")?botAvatar:"default"},d=>{panel="info";store.refreshGroup()})
                    }}
                }
                ListView {
                    Layout.fillHeight:true;Layout.fillWidth:true;clip:true
                    model:panel==="info"?store.activeGroupMembers.concat(root.botList):[]
                    delegate:ItemDelegate {
                        width:ListView.view.width;height:52
                        contentItem:RowLayout {
                            AvatarItem {source:modelData.avatarUrl||"";fallbackText:modelData.name.slice(0,1);circle:true;maskColor:Theme.sidebarSurface}
                            LabelText {text:modelData.name;Layout.fillWidth:true}
                            LabelText {text:modelData.isBot?"AI":modelData.userId===current?.ownerId?"群主":"";font.pixelSize:12;color:Theme.accent}
                        }
                        onClicked:root.openPerson(modelData,"info")
                    }
                }
            }
        }
    }
    Rectangle {
        visible:!!toast.text && root.visible;anchors.horizontalCenter:parent.horizontalCenter;anchors.top:parent.top;anchors.topMargin:14
        width:Math.min(root.width-36,toast.implicitWidth+36);height:40;radius:12;color:"#243b52"
        LabelText {id:toast;anchors.centerIn:parent;width:parent.width-24;text:warning||errorText;horizontalAlignment:Text.AlignHCenter;color:"white";onTextChanged:expire.restart()}
        Timer {id:expire;interval:4200;onTriggered:{warning="";if(!demoMode){store.notice="";store.transfer=""}}}
    }
    Shortcut {sequence:"Escape";enabled:root.panel!=="";onActivated:root.panel=""}
}
