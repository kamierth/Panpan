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
    readonly property bool privateAI: !!current?.privateAI
    property bool creatingPrivate:false
    property bool resumeCreation:false
    property var savedConfigs:demoMode?[]:store.configs
    readonly property var sites:["https://platform.deepseek.com/api_keys","https://platform.openai.com/api-keys","https://aistudio.google.com/apikey","https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey"]
    readonly property var providers:["deepseek","openai","gemini","doubao","custom"]
    readonly property var arkIds:["doubao-seed-2-1-lite-260915","kimi-k3-1-pro-261024","glm-5-3-flash-260828"]
    readonly property var arkNames:["豆包 Seed 2.1 Lite","Kimi K3.1 Pro","GLM 5.3 Flash"]
    readonly property bool customProvider:provider.currentIndex===4
    function previewProvider(c){
        if(c?.provider!=="doubao")return c?.provider
        let m=String(c.model||"").toLowerCase()
        if(m.startsWith("kimi"))return "kimi"
        if(m.startsWith("glm")||m.startsWith("chatglm"))return "glm"
        if(!m.startsWith("doubao-"))return "ark"
        return "doubao"
    }
    function selectArk(index){
        if(index<0||index>=arkIds.length){modelId.clear();modelId.forceActiveFocus();return}
        if(!cfgName.text.trim() || arkNames.includes(cfgName.text))cfgName.text=arkNames[index]
        modelId.text=arkIds[index]
    }
    readonly property var efforts:provider.currentIndex===0?["default","low","high","max"]:provider.currentIndex===3?["default","high"]:["default","low","medium","high"]
    function fillPreset(){
        let i=provider.currentIndex
        baseField.clear()
        cfgName.text=i===3?arkNames[0]:i===4?"":provider.currentText
        modelId.text=["deepseek-flash","gpt-5.4-mini","gemini-helium",arkIds[0],""][i]
        effort.currentIndex=0;secret.clear()
    }
    function fillConfig(i){
        saved.currentIndex=i
        let c=savedConfigs[i-1]
        provider.currentIndex=c?providers.indexOf(c.provider):0
        fillPreset()
        if(c){
            baseField.text=c.baseUrl||""
            cfgName.text=c.name
            modelId.text=c.model
            effort.currentIndex=c.effort==="none"?0:Math.max(0,efforts.indexOf(c.effort))
        }
    }
    function openConfigs(resume=false){
        resumeCreation=resume;panel="configs";fillConfig(0)
    }
    property bool testing:false
    property string testResult:""
    property bool testPassed:false
    property int testSerial:0
    readonly property string testFields:[baseField.text,provider.currentIndex,modelId.text,effort.currentIndex,saved.currentIndex].join("|")
    onTestFieldsChanged:testResult=""
    function saveConfig(testOnly=false){
        let c=savedConfigs[saved.currentIndex-1]
        if(!cfgName.text.trim()||!modelId.text.trim()||(!c&&!secret.text.trim())){warning="请填写配置名称、模型与 API Key";return}
        let base=customProvider?baseField.text.trim().replace(/\/+$/,"").replace(/\/chat\/completions$/,""):""
        if(customProvider&&!base.startsWith("https://")){warning="请输入 HTTPS 接口地址";return}
        if(c&&(c.provider!==providers[provider.currentIndex]||(c.baseUrl||"")!==base)&&!secret.text.trim()){warning="更换服务商或地址需要重新填写密钥";return}
        let args={baseUrl:base,name:cfgName.text.trim(),model:modelId.text.trim(),provider:providers[provider.currentIndex],key:secret.text.trim(),effort:provider.currentIndex>=4?"default":efforts[effort.currentIndex]}
        if(c)args.cid=c.cid
        if(testOnly){
            if(!wire.connected){warning="服务未连接";return}
            testing=true;testResult=""
            let serial=++testSerial
            store.req("testConfig",args,err=>{
                if(serial!==testSerial)return
                testing=false;testPassed=!err;testResult=err||"连接成功，模型已回复"
            })
            return
        }
        let before=savedConfigs.map(v=>v.cid)
        store.req("saveConfig",args,d=>{
            store.configs=d.configs;secret.clear();store.refreshGroup()
            let i=d.configs.findIndex(v=>c?v.cid===c.cid:!before.includes(v.cid))
            if(resumeCreation){panel="bot";botConfig.currentIndex=i+1}
            else fillConfig(i+1)
            store.notice="配置已保存"
        })
    }
    function newBot(priv){
        creatingPrivate=priv;botName.clear();prompt.clear();botAvatar=Theme.defaultPhoto
        botConfig.currentIndex=savedConfigs.length?1:0;panel="bot"
    }
    property bool group: !!current && current.chatType === "group"
    property string panel: ""
    property string draftAvatar: ""
    property string warning: ""
    property string selectedText: ""
    property string selectedAuthor: ""
    property var retryRow:null
    property bool recallAllowed:false
    property var historyRows:null
    property string highlighted:""
    property int navigation:0
    function backToLatest(){
        navigation++
        historyRows=null
        highlighted=""
        Qt.callLater(timeline.jumpToEnd)
    }
    function locate(hit){
        const sid=hit.kind+"_"+hit.sessionTarget
        if(!store.sessions.some(x=>x.sessionId===sid))return
        if(store.activeSessionId!==sid)store.selectSession(sid)
        search.clear()
        if(records.narrow)records.visible=false
        const token=++navigation
        store.req("history",{kind:hit.kind,target:hit.sessionTarget,around:hit.mid},d=>{
            if(token!==navigation||sid!==store.activeSessionId)return
            historyRows=d.messages.map(m=>store.messageRow(m))
            highlighted=hit.mid
            highlightTimer.restart()
            Qt.callLater(()=>{
                if(token!==navigation)return
                timeline.forceLayout()
                let i=historyRows.findIndex(r=>r.msgId===hit.mid)
                if(i>=0)timeline.positionViewAtIndex(i,ListView.Center)
                timeline.forceLayout()
                if(i>=0&&timeline.itemAtIndex(i)?.height>timeline.height)timeline.positionViewAtIndex(i,ListView.Beginning)
            })
        })
    }
    Timer {id:highlightTimer;interval:2000;onTriggered:root.highlighted=""}
    property string selectedMid:""
    property var selectedAttachment: null
    signal openRoleManagerRequested(string roleId)
    signal openSettingsRequested()
    color: Theme.contentSurface
    function activateRoleInComposer(r) { composer.setTargetRole(r) }
    function openLeftTab(t) { if(t==="roles") panel="roles"; else panel="" }
    function openMentionPreview() { composer.openMentionMenu() }
    function previewMenu(){actions.showAt(root,width-2,height-2)}
    function resetPreview() {actions.close();composer.dismissPicker();composer.activeRole=null}
    function editProfile() {
        nickname.text=store.currentUserName;
        draftAvatar=store.currentUserAvatar; warning=""; panel="me"
    }
    function photo(s) {
        if (!s) return ""
        if (s.privateAI || s.chatType === "private") return s.avatarUrl
        if (s.avatarUrl && s.avatarUrl.toString().startsWith("data:")) return s.avatarUrl
        return ""
    }
    property bool editingGroupName: false
    function saveGroupName() {
        let name = renameGroupField.text.trim()
        if (!name || !root.group || root.privateAI || !root.owner || !current) return
        let gid = current.targetId
        store.req("renameGroup", {gid, name}, d => {
            if (d.group) store.applyGroupInfo(d.group)
            editingGroupName = false
            store.notice = "群名称已更新"
        })
    }
    function choose(sid) { store.selectSession(sid); panel=""; search.clear() }
    onPanelChanged: {
        if(panel!=="configs" && secret){secret.clear();testSerial++;testing=false;testResult=""}
        if(panel!=="person"){memoryExpanded=false;memoryClearConfirm=false}
        if(panel!=="info")editingGroupName=false
        warning=""; composer.dismissPicker()
    }
    component LabelText: Text {
        font.family: Theme.fontUI; font.pixelSize: 14; color: Theme.textPrimary
        textFormat: Text.PlainText; elide: Text.ElideRight; verticalAlignment: Text.AlignVCenter
    }
    component Tool: ToolButton {
        id: t
        property string glyph
        property string hint
        implicitWidth: 34; implicitHeight: 34; hoverEnabled: true
        PanTip { visible: parent.hovered; text: parent.hint; delay: 400 }
        Accessible.name: hint
        background: Rectangle { radius: 9; color: t.hovered ? Theme.hoverSurface : "transparent" }
        contentItem: Item { LucideIcon { anchors.centerIn:parent; width:20;height:20; name:t.glyph; iconColor: t.hovered?Theme.accent:Theme.textSecondary } }
    }
    component CreateOption: ItemDelegate {
        id:option
        required property string glyph
        width:parent.width;height:40;hoverEnabled:true
        leftPadding:12;rightPadding:12
        background:Rectangle {radius:7;color:option.hovered||option.visualFocus?Theme.hoverSurface:"transparent"}
        contentItem:RowLayout {
            spacing:11
            LucideIcon {name:option.glyph;Layout.preferredWidth:18;Layout.preferredHeight:18;iconColor:Theme.textPrimary}
            LabelText {text:option.text;Layout.fillWidth:true}
        }
    }
    component Field: TextField {
        Layout.fillWidth:true; implicitHeight:38; leftPadding:12; rightPadding:10
        color:Theme.textPrimary; placeholderTextColor:Theme.textSecondary; font.family:Theme.fontUI
        background:Rectangle { radius:10;color:Theme.subtleSurface;border.color:parent.activeFocus?Theme.accent:"transparent" }
    }
    component Choice: ComboBox {
        id:choice
        implicitHeight:36
        implicitWidth:160
        background:Rectangle {radius:9;color:Theme.subtleSurface;border.color:choice.down?Theme.accent:"transparent"}
        contentItem:LabelText {text:choice.displayText;leftPadding:9;rightPadding:24}
        indicator:LucideIcon {name:"chevronDown";width:16;height:16;x:choice.width-25;y:10;iconColor:Theme.textSecondary}
        delegate:ItemDelegate {
            required property int index
            required property var modelData
            width:choice.width-10
            height:34
            contentItem:LabelText {text:modelData}
            background:Rectangle {radius:7;color:parent.hovered||choice.currentIndex===index?Theme.hoverSurface:"transparent"}
        }
        popup:Popup {
            y:choice.height+3;width:choice.width;padding:5;margins:8
            implicitHeight:Math.min(205,contentItem.implicitHeight+10)
            contentItem:ListView {clip:true;boundsBehavior:Flickable.StopAtBounds;boundsMovement:Flickable.StopAtBounds;implicitHeight:contentHeight;model:choice.delegateModel;currentIndex:choice.highlightedIndex;ScrollBar.vertical:ScrollBar{}}
            background:Rectangle {radius:10;color:Theme.cardSurface;border.color:Theme.borderHairline}
        }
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
        anchors.rightMargin:records.visible&&!records.narrow?records.width:0
        Rectangle {
            Layout.fillHeight:true; Layout.preferredWidth: root.width<830 ? 222 : 286
            color:Theme.sidebarSurface
            ColumnLayout {
                anchors.fill:parent; spacing:0
                RowLayout {
                    Layout.fillWidth:true; Layout.margins:12;spacing:7
                    Tool {glyph:"menu";hint:"我的";onClicked:root.editProfile()}
                    Field {id:search;placeholderText:"搜索会话、消息或号码";implicitHeight:34
                        onAccepted:{
                            if(root.numberQuery)root.lookupNumber(false)
                            else if(text.trim()&&!demoMode)records.openSearch(true,text.trim())
                        }}
                    Tool {
                        id:newChat;glyph:"plus";hint:"创建群聊或 AI 私聊"
                        onClicked:creationMenu.visible?creationMenu.close():creationMenu.open()
                        Popup {
                            id:creationMenu
                            x:newChat.width-width;y:newChat.height+5
                            width:178;padding:5;margins:6;focus:true
                            closePolicy:Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
                            background:Rectangle {radius:11;color:Theme.cardSurface;border.color:Theme.borderHairline}
                            contentItem:Column {
                                spacing:2
                                CreateOption {
                                    text:"创建 AI 私聊";glyph:"message"
                                    onClicked:{creationMenu.close();root.newBot(true)}
                                }
                                CreateOption {
                                    text:"创建群聊";glyph:"users"
                                    onClicked:{creationMenu.close();groupName.clear();root.panel="newGroup";groupName.forceActiveFocus()}
                                }
                            }
                        }
                    }
                }
                CreateOption {
                    visible:!demoMode&&search.text.trim().length>0
                    Layout.fillWidth:true;Layout.leftMargin:10;Layout.rightMargin:10
                    glyph:"search";text:"搜索全部聊天记录"
                    onClicked:records.openSearch(true,search.text.trim())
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
                    id:sidebar;objectName:"sessionList"
                    boundsBehavior:Flickable.StopAtBounds
                    property var rows:store.sessions
                    onRowsChanged:Qt.callLater(syncRows)
                    function syncRows(){
                        let offset=contentY-originY
                        model=rows
                        forceLayout()
                        contentY=originY+Math.max(0,Math.min(offset,contentHeight-height))
                    }
                    delegate:ItemDelegate {
                        id:entry
                        required property var modelData
                        readonly property var s:modelData
                        width:ListView.view.width; height:visible?70:0
                        visible:(s.title+" "+s.targetId).toLowerCase().includes(search.text.trim().toLowerCase())
                        onClicked:root.choose(s.sessionId)
                        TapHandler {
                            enabled:!demoMode
                            acceptedButtons:Qt.RightButton
                            onTapped:(point,button)=>{
                                let pos=entry.mapToItem(sessionMenu.parent,point.position.x,point.position.y)
                                root.removing=entry.s
                                sessionMenu.x=Math.max(6,Math.min(pos.x,sessionMenu.parent.width-sessionMenu.width-6))
                                sessionMenu.y=Math.max(6,Math.min(pos.y,sessionMenu.parent.height-sessionMenu.height-6))
                                sessionMenu.open()
                            }
                        }
                        background: Rectangle {radius:12;color:entry.s.sessionId===store.activeSessionId?Theme.activeSurface:entry.hovered?Theme.hoverSurface:"transparent"}
                        contentItem:RowLayout {
                            spacing:11
                            AvatarItem { Layout.preferredWidth:44;Layout.preferredHeight:44;circle:true;source:root.photo(entry.s);isGroup:entry.s.chatType==="group"&&!entry.s.privateAI;fallbackColor:entry.s.avatarColor||"#548ED4";maskColor:entry.s.sessionId===store.activeSessionId?Theme.activeSurface:entry.hovered?Theme.hoverSurface:Theme.sidebarSurface;fallbackText:entry.s.avatarFallback }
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
                        RowLayout {
                            Layout.fillWidth:true;spacing:6
                            LabelText {
                                text:store.currentUserName
                                Layout.fillWidth:true
                                font.weight:Font.DemiBold
                                elide:Text.ElideRight
                                TapHandler {onTapped:root.editProfile()}
                            }
                            Rectangle {
                                id:connPill
                                visible:!demoMode
                                readonly property bool ok:wire.connected
                                implicitWidth:connRow.implicitWidth+10
                                implicitHeight:18
                                radius:9
                                Layout.alignment:Qt.AlignVCenter
                                color:ok?(Theme.darkMode?"#142E22":"#ECFDF5"):Theme.statusDangerBg
                                border.width:1
                                border.color:ok?(Theme.darkMode?"#1F513A":"#A7F3D0"):Theme.statusDangerBdr
                                RowLayout {
                                    id:connRow
                                    anchors.centerIn:parent
                                    spacing:4
                                    Rectangle {
                                        width:6;height:6;radius:3
                                        color:connPill.ok?"#22C55E":Theme.statusDanger
                                    }
                                    Text {
                                        text:connPill.ok?"在线":"已断开"
                                        color:connPill.ok?(Theme.darkMode?"#4ADE80":"#15803D"):Theme.statusDanger
                                        font.family:Theme.fontUI
                                        font.pixelSize:10
                                        font.weight:Font.Medium
                                    }
                                }
                                PanTip { visible: connHover.hovered; text: connPill.ok?"已连接到服务端":"连接已断开，点击重连"; delay: 300 }
                                HoverHandler {id:connHover;cursorShape:connPill.ok?Qt.ArrowCursor:Qt.PointingHandCursor}
                                TapHandler {
                                    enabled:!connPill.ok
                                    onTapped:wire.open()
                                }
                            }
                        }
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
                        LabelText {text:current?current.title:"Panpan";font.pixelSize:16;font.weight:Font.DemiBold;Layout.fillWidth:true}
                        LabelText {text:root.privateAI?"AI 私聊":current?(root.group?(!demoMode&&!store.activeGroupMembers.length?(store.loadFailed?"群资料加载失败":"加载群资料中…"):store.activeGroupMembers.length+" 位成员"+(root.botList.length?" · "+root.botList.length+" 个 AI":"")):"私聊"):"选择或创建会话";font.pixelSize:12;color:Theme.textSecondary;Layout.fillWidth:true}
                        TapHandler {onTapped:root.details()}
                    }

                    RowLayout {
                        visible:!demoMode && !!current && !root.group
                        spacing:5
                        Rectangle {implicitWidth:7;implicitHeight:7;radius:4;color:store.peerOnline===true?"#25B86C":Theme.textMuted}
                        LabelText {text:store.peerOnline===true?"在线":store.peerOnline===false?"离线":"查询中";color:Theme.textSecondary;font.pixelSize:12}
                    }
                    Tool {visible:!!current&&!demoMode;glyph:"search";hint:"搜索聊天记录";onClicked:records.openSearch(false,"")}
                    Tool {visible:root.privateAI && !demoMode && root.botList.length>0;glyph:"refresh";hint:"开启新话题（清空 AI 记忆）";onClicked:newTopicConfirm.open()}
                    Tool {visible:!!current;glyph:root.group&&!root.privateAI?"users":"info";hint:"会话详情";onClicked:root.details()}
                }
                Rectangle {width:parent.width;height:1;anchors.bottom:parent.bottom;color:Theme.borderSubtle}
            }
            ListView {
                id:timeline;objectName:"messageList"
                Layout.fillWidth:true;Layout.fillHeight:true;clip:true;topMargin:12;bottomMargin:12
                cacheBuffer:1600
                boundsBehavior:Flickable.StopAtBounds
                maximumFlickVelocity:6000
                flickDeceleration:3200
                property real wheelTargetY:0
                function jumpToEnd(){
                    if(root.historyRows)return
                    wheelAnim.stop()
                    positionViewAtEnd()
                    forceLayout()
                    contentY= Math.max(originY-topMargin,originY+contentHeight-height+bottomMargin)
                }
                NumberAnimation {
                    id:wheelAnim
                    target:timeline
                    property:"contentY"
                    duration:120
                    easing.type:Easing.OutCubic
                }
                WheelHandler {
                    acceptedDevices:PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel:event=>{
                        let minY=timeline.originY-timeline.topMargin
                        let maxY=Math.max(minY,timeline.originY+timeline.contentHeight+timeline.bottomMargin-timeline.height)
                        if(event.pixelDelta.y!==0){
                            wheelAnim.stop()
                            timeline.contentY=Math.max(minY,Math.min(maxY,timeline.contentY-event.pixelDelta.y*1.35))
                        }else if(event.angleDelta.y!==0){
                            let base=wheelAnim.running?timeline.wheelTargetY:timeline.contentY
                            let step=-(event.angleDelta.y/120.0)*130
                            timeline.wheelTargetY=Math.max(minY,Math.min(maxY,base+step))
                            wheelAnim.from=timeline.contentY
                            wheelAnim.to=timeline.wheelTargetY
                            wheelAnim.restart()
                        }
                        event.accepted=true
                    }
                }
                property var rows:root.historyRows||store.activeMessages
                readonly property var streams:demoMode||root.historyRows?[]:(store.activeStreams||[])
                footer:Column {
                    width:timeline.width
                    property real previous:0
                    onHeightChanged:{
                        let growth=height-previous
                        previous=height
                        if(growth>0 && !timeline.dragging && !wheelAnim.running &&
                           (timeline.atYEnd || timeline.contentY+timeline.height >= y+height-growth+timeline.bottomMargin-3))
                            Qt.callLater(timeline.jumpToEnd)
                    }
                    Repeater {
                        model:timeline.streams.length
                        delegate:MessageDelegate {
                            readonly property var draft:timeline.streams[index]
                            readonly property var bot:store.bots.find(b=>b.id===draft?.bid)
                            width:timeline.width
                            streaming:true
                            msgId:"stream_"+(draft?.mid||"")
                            senderName:bot?.name||"AI"
                            senderAvatar:"AI";photo:bot?.avatarUrl||""
                            senderColor:"#458BD0";msgKind:"ai";targetRole:"";msgTime:""
                            rawText:draft?.text||""
                            segments:[];isOwn:false;groupedWithPrev:false;groupedWithNext:false
                            onCopyRequested:txt=>backend.copyToClipboard(txt)
                        }
                    }
                }
                property string shownSession:""
                property string session:store.activeSessionId
                onRowsChanged:Qt.callLater(syncRows)
                onSessionChanged:Qt.callLater(syncRows)
                function syncRows(){
                    let follow=session!==shownSession || !count || atYEnd
                    let first=indexAt(1,contentY+1)
                    let item=itemAtIndex(first)
                    let mid=item?.modelData?.msgId
                    let dy=item?contentY-item.y:0
                    let offset=contentY-originY
                    wheelAnim.stop()
                    shownSession=session
                    model=rows
                    forceLayout()
                    if(root.historyRows)return
                    if(follow){jumpToEnd();Qt.callLater(timeline.jumpToEnd);return}
                    let i=mid?rows.findIndex(m=>m.msgId===mid):-1
                    if(i>=0){
                        positionViewAtIndex(i,ListView.Beginning)
                        forceLayout()
                    }
                    let anchor=i>=0?itemAtIndex(i):null
                    contentY=anchor?anchor.y+dy:originY+offset
                    returnToBounds()
                }
                onHeightChanged:if(atYEnd)Qt.callLater(timeline.jumpToEnd)
                ScrollBar.vertical:ScrollBar {}
                delegate:Item {
                    id:line
                    required property var modelData
                    required property int index
                    width:ListView.view.width;height:bubble.height+(stopCaption.visible?22:0)
                    LabelText {
                        id:stopCaption
                        visible:!!line.modelData.stopped&&line.modelData.rawText!=="已停止生成"
                        anchors.top:bubble.bottom;anchors.left:parent.left;anchors.leftMargin:65
                        text:"已停止生成";font.pixelSize:12;color:Theme.textMuted
                    }
                    Rectangle {
                        anchors.fill:parent;color:Theme.accentSoftBg
                        opacity:root.highlighted===line.modelData.msgId?1:0
                        Behavior on opacity {NumberAnimation {duration:180}}
                    }
                    MessageDelegate {
                        id:bubble;width:parent.width;index:line.index
                        editableRecall:!!modelData.editText
                        onReedit:composer.restoreRecall(modelData.editText)
                        quote:modelData.quote||null;attachment:modelData.file||null
                        onRetrieve:show=>{if(show)wire.preview(attachment);else{saveFile.attachment=attachment;saveFile.open()}}
                        msgId:modelData.msgId;msgKind:modelData.msgKind;senderName:modelData.senderName
                        senderAvatar:modelData.senderAvatar;photo:modelData.senderAvatarUrl;senderColor:modelData.senderColor
                        targetRole:modelData.targetRole;msgTime:modelData.msgTime;rawText:modelData.rawText
                        segments:modelData.segments;isOwn:modelData.isOwn
                        groupedWithPrev:modelData.groupedWithPrev;groupedWithNext:modelData.groupedWithNext
                        onCopyRequested:txt=>backend.copyToClipboard(txt)
                        onContextMenuRequested:(x,y,raw,selection,author)=>{
                            root.retryRow=modelData
                            root.recallAllowed=!demoMode && modelData.msgKind!=="system" &&
                                (modelData.isOwn ? Date.now()+store.clockOffset-modelData.ts<120000 : root.owner&&!root.privateAI)
                            root.selectedMid=modelData.msgId;root.selectedText=selection||raw;root.selectedAuthor=author;root.selectedAttachment=modelData.file||null;actions.showAt(Overlay.overlay,x,y)
                        }
                    }
                }
                LabelText {anchors.centerIn:parent;visible:!timeline.count;text:!current?"搜索个人号码开始私聊，或点 ＋ 创建群聊":!demoMode&&store.loadingHistory?"正在加载消息…":!demoMode&&store.loadFailed?"消息暂时无法加载":"还没有消息";color:Theme.textSecondary}
            }
            Button {
                visible:!demoMode && store.loadFailed && !!current
                Layout.alignment:Qt.AlignHCenter;flat:true;palette.buttonText:Theme.accent
                text:"会话加载不完整，点击重试"
                onClicked:store.selectSession(store.activeSessionId)
            }
            Action {
                visible:!!root.historyRows;secondary:true;text:"返回最新消息 ↓"
                Layout.alignment:Qt.AlignHCenter;Layout.fillWidth:false;Layout.preferredWidth:148
                onClicked:root.backToLatest()
            }
            LabelText {
                visible:!demoMode&&!!store.reconnecting
                text:"连接中断，正在重新连接…";color:Theme.textSecondary;Layout.leftMargin:20
            }
            RowLayout {
                readonly property var failure:demoMode?null:store.failedSends?.[0]
                id:deliveryNotice
                visible:!!failure&&!store.reconnecting
                Layout.fillWidth:true;Layout.leftMargin:20;Layout.rightMargin:14
                LabelText {text:"发送失败  "+(deliveryNotice.failure?.label||"");color:Theme.statusDanger;Layout.fillWidth:true;elide:Text.ElideRight;maximumLineCount:1}
                Action {text:"重试";secondary:true;onClicked:store.retrySend(deliveryNotice.failure)}
                Tool {glyph:"close";hint:"放弃这条消息";onClicked:store.dismissSend(deliveryNotice.failure)}
            }
            LabelText {visible:store.aiThinking&&!timeline.streams.length;Layout.leftMargin:22;text:store.aiThinkingRole+" 正在回复…";color:Theme.accent}
            ComposerBar {
                id:composer
                generations:demoMode?[]:store.currentQuestions.filter(q=>!!q.mid)
                onStopRequested:mid=>store.req("stopBot",{questionMid:mid})
                allowImages:true;allowFiles:!root.privateAI
                targetSupportsVision: root.privateAI
                                      ? (root.botList.length > 0 ? root.botList[0].supportsVision !== false : true)
                                      : (composer.activeRole ? composer.activeRole.supportsVision !== false : true)
                visible:!!current;roles:root.privateAI?[]:root.botList;connected:!!current && (!root.privateAI||root.botList.length>0) && (demoMode || (wire.connected&&!store.reconnecting))
                onAttach:picture=>root.pick(picture?"picture":"file")
                sessionKey:store.currentUserId+"/"+store.activeSessionId
                onManageRolesRequested:root.details()
                onSendMessageRequested:(txt,role,imgAtt)=>{
                    if(root.historyRows)root.backToLatest()
                    if(imgAtt){
                        if(!composer.targetSupportsVision){
                            root.warning="当前 AI 模型不支持多模态识图，请切换到支持视觉的模型（如 Gemini、豆包或 GPT）"
                            return
                        }
                        if(imgAtt.fid){
                            store.sendMessage(txt,role,imgAtt.fid,composer.reply?.mid)
                            Qt.callLater(timeline.jumpToEnd)
                        }else if(imgAtt.localUrl){
                            if(!current)return
                            store.queueUpload(imgAtt.localUrl,true,txt,role,composer.reply?.mid)
                        }
                    }else{
                        store.sendMessage(txt,role,"",composer.reply?.mid)
                        Qt.callLater(timeline.jumpToEnd)
                    }
                }
            }
        }
    }
    Shortcut {
        sequence:"Ctrl+F";enabled:!!current&&!demoMode&&root.visible&&!root.panel
        onActivated:records.openSearch(false,"")
    }
    Rectangle {
        id:records;objectName:"historyPanel"
        visible:false
        // Catch wheel events left unhandled by the results, including at either edge.
        MouseArea {
            anchors.fill:parent
            onWheel:event=>{event.accepted=true}
        }
        readonly property bool narrow:root.width<1060
        anchors.right:parent.right;anchors.top:parent.top;anchors.bottom:parent.bottom
        width:narrow?Math.min(350,root.width-(root.width<830?222:286)):320
        color:Theme.sidebarSurface
        property bool globalMode:false
        property bool filtered:false
        property var hits:[]
        property string status:""
        property bool more:false
        property int serial:0
        function openSearch(all,query){
            wheelAnim.stop()
            timeline.cancelFlick()
            globalMode=all;filtered=false
            senderField.clear();dateField.clear();category.currentIndex=0
            keyword.text=query
            visible=true;keyword.forceActiveFocus()
            run(false)
        }
        onVisibleChanged:if(!visible){serial++;delay.stop();hits=[];status="";more=false}
        function changed(){
            serial++;more=false
            if(visible)delay.restart()
        }
        function run(append){
            delay.stop()
            if(!visible)return
            let args={query:keyword.text.trim(),sender:senderField.text.trim(),date:dateField.text.trim(),
                      category:["","text","image","file","link"][category.currentIndex]}
            if(!globalMode){
                if(!current)return
                args.kind=current.chatType==="group"?"group":"dm"
                args.target=current.targetId
            }
            if(append&&hits.length)args.before=hits[hits.length-1].mid
            else hits=[]
            let token=++serial
            more=false
            if(!args.query&&!args.sender&&!args.date&&!args.category){status="输入关键词或选择筛选条件";return}
            if(args.date&&!/^\d{4}-\d{2}-\d{2}$/.test(args.date)){status="日期格式为 YYYY-MM-DD";return}
            status="正在查找…"
            const y=results.contentY-results.originY
            if(!store.req("searchMessages",args,d=>{
                if(token!==serial)return
                if(d.error){status=d.error;return}
                hits=append?hits.concat(d.messages):d.messages
                more=!!d.more
                status=hits.length?"":"未找到相关消息"
                results.forceLayout()
                if(append)results.contentY=results.originY+y
                else results.positionViewAtBeginning()
            }))status="服务未连接"
        }
        Timer {id:delay;interval:260;onTriggered:records.run(false)}
        Rectangle {width:1;height:parent.height;color:Theme.borderSubtle}
        ColumnLayout {
            anchors.fill:parent;anchors.margins:14;spacing:9
            RowLayout {
                LabelText {Layout.fillWidth:true;text:records.globalMode?"全部聊天记录":"聊天记录";font.weight:Font.DemiBold;font.pixelSize:16}
                Action {text:records.filtered?"收起":"筛选";secondary:true;Layout.fillWidth:false;Layout.preferredWidth:54;onClicked:records.filtered=!records.filtered}
                Tool {glyph:"close";hint:"关闭搜索";onClicked:records.visible=false}
            }
            Field {
                id:keyword;objectName:"recordKeyword";placeholderText:records.globalMode?"搜索全部会话":"搜索当前会话"
                maximumLength:80;onTextEdited:records.changed();onAccepted:records.run(false)
                Keys.onEscapePressed:records.visible=false
            }
            ColumnLayout {
                visible:records.filtered;Layout.fillWidth:true;spacing:8
                Field {id:senderField;placeholderText:"发送人昵称";maximumLength:40;onTextEdited:records.changed()}
                Field {id:dateField;placeholderText:"日期  YYYY-MM-DD";maximumLength:10;onTextEdited:records.changed()}
                Choice {id:category;Layout.fillWidth:true;model:["全部类型","文字","图片","文件","链接"];onActivated:records.run(false)}
            }
            LabelText {visible:!!records.status;text:records.status;Layout.fillWidth:true;color:Theme.textSecondary;font.pixelSize:12}
            ListView {
                id:results;objectName:"recordResults";Layout.fillWidth:true;Layout.fillHeight:true
                model:records.hits;clip:true;boundsBehavior:Flickable.StopAtBounds
                ScrollBar.vertical:ScrollBar{}
                footer:Action {
                    width:results.width;height:records.more?36:0;visible:records.more
                    text:"查看更多";secondary:true;onClicked:records.run(true)
                }
                delegate:ItemDelegate {
                    id:hit;required property var modelData
                    width:results.width;padding:10;hoverEnabled:true
                    background:Rectangle {radius:8;color:hit.hovered?Theme.hoverSurface:"transparent"}
                    contentItem:ColumnLayout {
                        spacing:4
                        LabelText {visible:records.globalMode;Layout.fillWidth:true;text:hit.modelData.title||"";font.weight:Font.DemiBold}
                        RowLayout {
                            LabelText {Layout.fillWidth:true;text:hit.modelData.name;color:Theme.accent;font.pixelSize:12}
                            LabelText {text:Qt.formatDateTime(new Date(Number(hit.modelData.ts)),"yy-MM-dd HH:mm");color:Theme.textSecondary;font.pixelSize:11}
                        }
                        LabelText {Layout.fillWidth:true;text:hit.modelData.text;wrapMode:Text.Wrap;maximumLineCount:3;font.pixelSize:13}
                        Rectangle {Layout.fillWidth:true;height:1;color:Theme.borderSubtle}
                    }
                    onClicked:root.locate(modelData)
                }
            }
        }
    }
    property var removing:null
    property bool editingName:false
    function confirmRemove(row){
        removing=row
        removal.open()
    }
    function saveBotName(){
        let name=renameField.text.trim()
        if(!name||!person?.isBot||!root.owner)return
        let sid=store.activeSessionId,bid=person.id
        store.req("renameBot",{gid:current.targetId,bid,name},d=>{
            store.applyBots(sid,d.bots)
            if(sid===store.activeSessionId && person?.id===bid)editingName=false
        })
    }
    Popup {
        id:sessionMenu;parent:Overlay.overlay;width:158;height:46;padding:5;focus:true
        background:Rectangle {radius:10;color:Theme.cardSurface;border.color:Theme.borderHairline}
        contentItem:ItemDelegate {
            background:Rectangle {radius:7;color:parent.hovered?Theme.hoverSurface:"transparent"}
            contentItem:RowLayout {
                spacing:9
                LucideIcon {name:"trash";implicitWidth:16;implicitHeight:16;iconColor:Theme.statusDanger}
                LabelText {text:root.removing?.privateAI?"删除私聊 AI":"删除会话";color:Theme.statusDanger;Layout.fillWidth:true}
            }
            onClicked:{sessionMenu.close();removal.open()}
        }
    }
    Popup {
        id:membership;parent:Overlay.overlay;anchors.centerIn:parent;width:354;padding:22
        modal:true;focus:true;closePolicy:Popup.CloseOnEscape
        property string op
        property string gid
        property string uid
        property string label
        function ask(action,member){
            if(!current||!root.group||root.privateAI||demoMode)return
            op=action;gid=current.targetId;uid=member?.userId||"";label=member?.name||current.title
            open()
        }
        background:Rectangle {radius:14;color:Theme.cardSurface;border.color:Theme.borderHairline}
        contentItem:ColumnLayout {
            spacing:15
            LabelText {text:(membership.uid?"移出":root.owner?"解散":"退出")+"「"+membership.label+"」？";font.pixelSize:17;font.bold:true;Layout.fillWidth:true;wrapMode:Text.Wrap}
            LabelText {
                Layout.fillWidth:true;wrapMode:Text.Wrap;color:Theme.textSecondary
                text:membership.uid?"移出后，对方将无法继续收发本群消息。":root.owner?"所有成员都将失去此群聊和聊天记录。解散后无法恢复。":"退出后将不再收到本群消息。"
            }
            RowLayout {
                Action {text:"取消";secondary:true;onClicked:membership.close()}
                Action {
                    text:membership.uid?"确认移出":root.owner?"确认解散":"确认退出"
                    background:Rectangle {radius:9;color:Theme.statusDanger}
                    onClicked:{
                        membership.close()
                        if(current?.targetId!==membership.gid)return
                        const args={gid:membership.gid}
                        if(membership.uid)args.uid=membership.uid
                        store.req(membership.op,args)
                    }
                }
            }
        }
    }
    Popup {
        id:removal;parent:Overlay.overlay;anchors.centerIn:parent;width:354;padding:22
        modal:true;focus:true;closePolicy:Popup.CloseOnEscape
        background:Rectangle {radius:14;color:Theme.cardSurface;border.color:Theme.borderHairline}
        contentItem:ColumnLayout {
            spacing:15
            LabelText {text:(root.removing?.privateAI?"删除私聊 AI":"删除会话")+"「"+(root.removing?.title||"")+"」？";font.pixelSize:17;font.bold:true;Layout.fillWidth:true}
            LabelText {
                Layout.fillWidth:true;wrapMode:Text.Wrap;color:Theme.textSecondary;lineHeight:1.3
                text:root.removing?.privateAI?"将永久删除这个 AI、聊天记录和附件。模型配置会保留。此操作无法撤销。":
                     (root.removing?.chatType==="group"?"不会退出群聊。":"不会影响对方。")+"聊天记录会保留，收到新消息后会话会重新出现。"
            }
            RowLayout {
                spacing:12
                Action {text:"取消";secondary:true;onClicked:removal.close()}
                Action {text:root.removing?.privateAI?"永久删除":"删除会话";background:Rectangle {radius:9;color:Theme.statusDanger}
                    onClicked:{removal.close();store.removeSession(root.removing)}}
            }
        }
    }
    Popup {
        id:newTopicConfirm;parent:Overlay.overlay;anchors.centerIn:parent;width:342;padding:22
        modal:true;focus:true;closePolicy:Popup.CloseOnEscape
        background:Rectangle {radius:14;color:Theme.cardSurface;border.color:Theme.borderHairline}
        contentItem:ColumnLayout {
            spacing:15
            LabelText {text:"开启新话题？";font.pixelSize:17;font.bold:true;Layout.fillWidth:true}
            LabelText {
                Layout.fillWidth:true;wrapMode:Text.Wrap;color:Theme.textSecondary;lineHeight:1.3
                text:"将清空 AI 的上下文记忆，让 AI 从新话题开始回答。聊天记录会保留。"
            }
            RowLayout {
                spacing:12
                Action {text:"取消";secondary:true;onClicked:newTopicConfirm.close()}
                Action {text:"清空记忆";onClicked:{
                    newTopicConfirm.close()
                    if(root.botList.length)store.clearBotMemory(current.targetId,root.botList[0].id)
                }}
            }
        }
    }
    MessageMenu {
        id:actions
        canRetry:!demoMode&&root.retryRow?.msgKind==="ai"&&!!root.retryRow.questionMid&&
                 (root.owner||root.retryRow.asker===store.currentUserId)&&
                 store.bots.some(b=>b.id===root.retryRow.botId)&&
                 !store.currentQuestions.some(q=>q.mid===root.retryRow.questionMid)
        onRetryChosen:{
            let row=root.retryRow
            root.backToLatest()
            store.generate({gid:current.targetId,bid:row.botId,retryMid:row.questionMid},row.senderName)
        }
        canRecall:root.recallAllowed
        onRecallChosen:store.req("recall",{mid:root.selectedMid})
        picture:!!root.selectedAttachment?.image
        onViewChosen:wire.preview(root.selectedAttachment)
        onSaveChosen:{saveFile.attachment=root.selectedAttachment;saveFile.open()}
        canAsk:!picture && !root.privateAI && root.botList.length>0
        canAskImage: root.botList.length>0 && !!(root.selectedAttachment && root.selectedAttachment.image && root.selectedAttachment.fid)
        onCopyChosen:backend.copyToClipboard(root.selectedText)
        onQuoteChosen:composer.insertQuote(root.selectedMid,root.selectedAuthor,root.selectedText,actions.picture)
        onAskChosen:composer.insertAiFollowup(root.selectedText)
        onAskImageChosen:{
            if(!root.selectedAttachment)return
            composer.pendingImage={fid:root.selectedAttachment.fid,name:root.selectedAttachment.name}
            if(!root.privateAI && !composer.activeRole && root.botList.length>0){
                let chosen=root.botList.find(b=>b.supportsVision===true)||root.botList[0]
                composer.setTargetRole(chosen)
            }
            composer.focusInput()
        }
    }
    property bool numberQuery: /^[0-9]+$/.test(search.text.trim())
    property var botList: !root.group?[]:demoMode?backend.roles.map((r,i)=>Object.assign({},r,{name:r.name+" #"+(i+1),isBot:true,avatarUrl:Theme.aiAvatarForRole(r.id)})):store.bots
    property bool owner: group && current.ownerId===store.currentUserId
    property var person: null
    property bool memoryExpanded: false
    property bool memoryClearConfirm: false
    property string previousPanel: ""
    property string pickerType: ""
    property string botAvatar: Theme.defaultPhoto
    property string errorText: demoMode?"":(store.notice||store.transfer)
    property bool selfProfile: !!person && person.userId===store.currentUserId
    function details(){
        if(!current)return
        if(privateAI){if(botList.length)openPerson(botList[0],"");return}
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
    function openPerson(u,back){
        editingName=false;memoryExpanded=false;memoryClearConfirm=false
        person=u;previousPanel=back;panel="person"
        if(u?.isBot && !demoMode && current)store.loadBotMemory(current.targetId,u.id)
    }
    property var foundGroup: null
    function lookupNumber(isGroup){
        let id=search.text.trim()
        if(!isGroup){lookupPerson(id);return}
        if(store.sessions.some(s=>!s.privateAI&&s.sessionId==="group_"+id)){choose("group_"+id);details();return}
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
        if(privateAI && kind==="file")return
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
        function onUpdatedProfile(u){if(root.person?.userId===u.userId)root.person=u}
        function onContact(person){root.openPerson(person,"")}
        function onEntered(){root.panel="";search.clear()}
        function onRecalled(mid){
            if(records.visible)records.run(false)
            if(composer.reply?.mid===mid)composer.reply=null
            if(root.selectedMid===mid)actions.close()
            if(root.historyRows){
                root.historyRows=root.historyRows.map(r=>{
                    if(r.msgId===mid)return store.activeMessages.find(v=>v.msgId===mid)||
                        store.messageRow({mid,ts:r.ts,from:"0",name:"系统",text:"该消息已撤回",recalled:true})
                    if(r.questionMid===mid)return Object.assign({},r,{questionMid:""})
                    return r.quote?.mid===mid?Object.assign({},r,{quote:null}):r
                })
            }
        }
        function onReconnectingChanged(){
            if(!store.reconnecting)return
            membership.close();removal.close();root.panel="";records.visible=false
            root.navigation++;root.historyRows=null;root.highlighted=""
        }
        function onActiveSessionIdChanged(){
            membership.close()
            root.navigation++;root.historyRows=null;root.highlighted=""
            if(!records.globalMode||!store.activeSessionId)records.visible=false
            actions.close();composer.reply=null}
        function onBotsChanged(){
            if(root.person?.isBot && root.panel==="person"){
                let updated=store.bots.find(b=>b.id===root.person.id)
                if(updated)root.person=updated
            }
            if(composer.activeRole)composer.activeRole=store.bots.find(b=>b.id===composer.activeRole.id)||null
        }
        function onAuthenticatedChanged(){membership.close();creationMenu.close();sessionMenu.close();removal.close();newTopicConfirm.close();root.removing=null;root.panel="";search.clear();composer.drafts={};root.person=null;root.memoryExpanded=false;root.memoryClearConfirm=false;root.editingGroupName=false}
    }
    Files.FileDialog {
        id:picker
        onAccepted:{
            if(pickerType==="editBot"){
                let src=wire.avatar(selectedFile)
                if(!src||!person?.isBot||!owner)return
                let sid=store.activeSessionId
                store.req("botAvatar",{gid:current.targetId,bid:person.id,avatar:src},d=>{
                    store.applyBots(sid,d.bots)
                    if(person?.isBot)person=Object.assign({},person,{avatarUrl:src})
                    store.notice="AI 头像已更新"
                })
            }else if(pickerType==="editGroup"){
                let src=wire.avatar(selectedFile)
                if(!src){warning="请重新选择有效图片";return}
                if(!root.owner||!current||root.privateAI)return
                let gid=current.targetId
                store.req("groupAvatar",{gid,avatar:src},d=>{
                    if(d.group)store.applyGroupInfo(d.group)
                    store.notice="群头像已更新"
                })
            }else if(pickerType==="me"||pickerType==="bot"){
                let src=wire.avatar(selectedFile)
                if(src){if(pickerType==="me")draftAvatar=src;else botAvatar=src}
                else warning="请重新选择有效图片"
            }else if(pickerType==="picture" && current && !demoMode && (root.privateAI || composer.activeRole !== null)){
                let raw=selectedFile.toString()
                let slash=raw.lastIndexOf("/")
                let fname=raw.slice(slash+1)
                try{fname=decodeURIComponent(fname)}catch(e){}
                composer.pendingImage={localUrl:selectedFile,name:fname}
            }else if(current && !privateAI)store.queueUpload(selectedFile,pickerType==="picture","","","")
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
            width:332;height:parent.height;x:panel==="info"||panel==="person"||(panel==="bot"&&!creatingPrivate)?parent.width-width:0;color:Theme.sidebarSurface
            MouseArea {anchors.fill:parent}
            ColumnLayout {
                anchors.fill:parent;anchors.margins:20;spacing:14
                RowLayout {
                    LabelText {text:panel==="me"?"我的":(panel==="info"||panel==="found")?"群聊资料":panel==="person"?(person?.isBot?"AI 资料":"个人资料"):panel==="configs"?"AI 调用接口设置":panel==="bot"?(creatingPrivate?"创建 AI 私聊":"添加群 AI"):panel==="newGroup"?"创建群聊":"新建会话";font.pixelSize:18;font.bold:true;Layout.fillWidth:true}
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
                ScrollView {
                    id:configScroll
                    visible:panel==="configs"
                    Layout.fillHeight:true;Layout.fillWidth:true
                    clip:true;contentWidth:availableWidth
                    ColumnLayout {
                        width:configScroll.availableWidth-8;spacing:7;enabled:!root.testing
                        LabelText {text:"已保存的配置";color:Theme.textSecondary}
                        Choice {
                            id:saved;Layout.fillWidth:true
                            model:["＋ 新建配置"].concat(root.savedConfigs.map(c=>c.name))
                            onActivated:root.fillConfig(currentIndex)
                        }
                        LabelText {text:"服务商"}
                        Choice {
                            id:provider;Layout.fillWidth:true;model:["DeepSeek","OpenAI","Google Gemini","火山方舟","自定义 · OpenAI 兼容"]
                            onActivated:root.fillPreset()
                        }
                        LabelText {visible:!root.customProvider;Layout.fillWidth:true;text:"前往 "+provider.currentText+" 获取 API Key ↗";font.pixelSize:12;color:Theme.accent
                            TapHandler {onTapped:Qt.openUrlExternally(root.sites[provider.currentIndex])}
                        }
                        LabelText {visible:root.customProvider;text:"接口地址 · Base URL"}
                        Field {id:baseField;visible:root.customProvider;placeholderText:"https://api.example.com/v1";maximumLength:420}
                        LabelText {visible:root.customProvider;Layout.fillWidth:true;wrapMode:Text.Wrap;font.pixelSize:12;color:Theme.textSecondary;text:"仅填写可信的公网 HTTPS 地址。请求会将密钥和对话发送至该地址下的 /chat/completions。"}
                        LabelText {visible:provider.currentIndex===3;text:"方舟模型"}
                        Choice {
                            visible:provider.currentIndex===3;Layout.fillWidth:true
                            model:root.arkNames.concat(["手动填写模型或接入点 ID"])
                            currentIndex:root.arkIds.includes(modelId.text)?root.arkIds.indexOf(modelId.text):root.arkIds.length
                            onActivated:index=>root.selectArk(index)
                        }
                        LabelText {text:root.customProvider?"服务商 / 配置名称":"配置名称"}
                        Field {id:cfgName;placeholderText:root.customProvider?"例如 我的服务商 · 模型名":"配置名称";maximumLength:32}
                        LabelText {text:"模型 ID"}
                        Field {id:modelId;placeholderText:"填写服务商支持的模型 ID"}
                        RowLayout {
                            visible:provider.currentIndex===0
                            Repeater {
                                model:["Flash","Pro"]
                                Button {
                                    id:preset
                                    Layout.fillWidth:true;Layout.preferredWidth:1;implicitHeight:34
                                    readonly property string modelKey:index===0?"deepseek-flash":"deepseek-v4-pro"
                                    readonly property bool selected:modelId.text.trim()===modelKey || (index===0 && modelId.text.trim()==="deepseek-v4-flash")
                                    onClicked:modelId.text=modelKey
                                    background:Rectangle {
                                        radius:8
                                        color:preset.selected?Theme.activeSurface:preset.hovered?Theme.hoverSurface:Theme.cardSurface
                                        border.color:preset.selected?Theme.accent:Theme.borderControl
                                    }
                                    contentItem:LabelText {
                                        text:modelData;horizontalAlignment:Text.AlignHCenter
                                        color:preset.selected?Theme.accent:Theme.textSecondary
                                        font.weight:preset.selected?Font.DemiBold:Font.Normal
                                        LucideIcon {visible:preset.selected;name:"check";iconColor:Theme.accent;anchors.right:parent.right;anchors.verticalCenter:parent.verticalCenter;width:15;height:15}
                                    }
                                }
                            }
                        }
                        LabelText {visible:provider.currentIndex<4;text:"回答模式"}
                        Choice {id:effort;visible:provider.currentIndex<4;Layout.fillWidth:true;model:provider.currentIndex===3?["快速模式（默认）","开启思考"]:provider.currentIndex===0?["快速模式（默认）","轻度思考","深度思考","最高强度思考"]:["快速模式（默认）","轻度思考","中等思考","深度思考"]}
                        Field {id:secret;onTextChanged:root.testResult="";echoMode:TextInput.Password;placeholderText:saved.currentIndex>0?"API Key（留空则保留）":"API Key";selectByMouse:true}
                        LabelText {text:"测试会调用一次模型，可能产生费用。群成员使用该 AI 时，调用费用由配置所有者承担。";Layout.fillWidth:true;wrapMode:Text.Wrap;font.pixelSize:12;color:Theme.textSecondary}
                        LabelText {visible:!!root.testResult;text:root.testResult;color:root.testPassed?Theme.accent:Theme.statusDanger;Layout.fillWidth:true;wrapMode:Text.Wrap}
                        RowLayout {
                            Action {enabled:!root.testing;secondary:true;text:root.testing?"测试中…":"测试连接";onClicked:root.saveConfig(true)}
                            Action {enabled:!root.testing;text:"保存配置";onClicked:root.saveConfig()}
                        }
                        Action {visible:saved.currentIndex>0;secondary:true;danger:true;text:"删除此配置";onClicked:{
                            let c=root.savedConfigs[saved.currentIndex-1]
                            if(c)store.req("deleteConfig",{cid:c.cid},d=>{store.configs=d.configs;root.fillConfig(0);store.notice="已删除配置"})
                        }}
                    }
                }
                ColumnLayout {
                    visible:panel==="found";spacing:12
                    LabelText {text:foundGroup?.name||"";font.pixelSize:18;Layout.fillWidth:true}
                    LabelText {text:"群号  "+(foundGroup?.gid||"");color:Theme.textSecondary}
                    Action {text:"加入群聊";onClicked:root.joinFound()}
                }
                ColumnLayout {
                    visible:panel==="newGroup";spacing:12
                    Field {id:groupName;placeholderText:"输入群名称";maximumLength:24;onAccepted:if(createButton.enabled)createButton.clicked()}
                    Action {id:createButton;text:"创建群聊";enabled:groupName.text.trim().length>0;opacity:enabled?1:0.5;onClicked:{
                        if(demoMode){let r=store.createGroup(groupName.text,"",[]);if(r.ok)root.panel="";else warning=r.error}
                        else store.req("create",{name:groupName.text.trim()},d=>{store.add(d.group,true);store.notice="群聊已创建"})
                    }}
                }
                ScrollView {
                    id:personScroll
                    visible:panel==="person"&&!!person
                    Layout.fillHeight:true;Layout.fillWidth:true
                    clip:true;contentWidth:availableWidth
                    ScrollBar.vertical:ScrollBar {}
                    ColumnLayout {
                        width:personScroll.availableWidth-8;spacing:12
                        AvatarItem {source:person?.avatarUrl||"";Layout.alignment:Qt.AlignHCenter;implicitWidth:78;implicitHeight:78;circle:true;maskColor:Theme.sidebarSurface}
                        RowLayout {
                            visible:!editingName;Layout.alignment:Qt.AlignHCenter
                            LabelText {text:person?.name||"";Layout.maximumWidth:215;font.pixelSize:18}
                            Tool {visible:!!person?.isBot && root.owner && !demoMode;glyph:"edit";hint:"修改 AI 名称"
                                onClicked:{renameField.text=person.baseName;editingName=true;renameField.forceActiveFocus();renameField.selectAll()}}
                        }
                        RowLayout {
                            visible:editingName
                            Field {id:renameField;maximumLength:24;placeholderText:"AI 名称";onAccepted:root.saveBotName();Keys.onEscapePressed:root.editingName=false}
                            Button {text:"保存";flat:true;enabled:!!renameField.text.trim();palette.buttonText:Theme.accent;onClicked:root.saveBotName()}
                            Tool {glyph:"close";hint:"取消";onClicked:root.editingName=false}
                        }
                        LabelText {text:person?.isBot?(privateAI?"私聊 AI":"群聊 AI · 输入 @ 呼叫"):"个人号码  "+(person?.userId||"");Layout.alignment:Qt.AlignHCenter;color:Theme.textSecondary}
                        LabelText {
                            visible:!!person?.isBot && !demoMode
                            text:"模型  "+(person?.model||"服务端默认")
                            Layout.fillWidth:true;horizontalAlignment:Text.AlignHCenter
                            wrapMode:Text.WrapAnywhere;font.pixelSize:12;color:Theme.textSecondary
                        }
                        Rectangle {
                            id:memoryCard
                            visible:!!person?.isBot && !demoMode
                            Layout.fillWidth:true
                            implicitHeight:memoryColumn.implicitHeight+24
                            radius:10;color:Theme.subtleSurface
                            ColumnLayout {
                                id:memoryColumn
                                anchors.left:parent.left;anchors.right:parent.right;anchors.top:parent.top;anchors.margins:12
                                spacing:8
                                RowLayout {
                                    Layout.fillWidth:true;spacing:8
                                    LabelText {text:"上下文记忆";font.weight:Font.DemiBold;Layout.fillWidth:true}
                                    Rectangle {
                                        visible:!!store.botMemory && (store.botMemory.compacting || store.botMemory.estimatedTokens !== undefined)
                                        implicitWidth:memoryStatus.implicitWidth+14;implicitHeight:20;radius:10
                                        color:store.botMemory?.compacting?Theme.statusWarnBg:Theme.accentSoftBg
                                        LabelText {
                                            id:memoryStatus
                                            anchors.centerIn:parent;font.pixelSize:11
                                            color:store.botMemory?.compacting?Theme.statusWarn:Theme.accent
                                            text:store.botMemory?.compacting?"压缩中…":"约 "+Number(store.botMemory?.estimatedTokens||0)+" tokens"
                                        }
                                    }
                                }
                                LabelText {
                                    Layout.fillWidth:true;font.pixelSize:12;color:Theme.textSecondary
                                    text:{
                                        if(store.botMemoryLoading)return "加载中…"
                                        let m=store.botMemory
                                        if(!m)return "暂无历史记忆"
                                        let n=Number(m.activeMessages||0)
                                        if(n>0)return "当前记住 "+n+" 条消息"+(m.hasSummary?" · 已生成摘要":"")
                                        return m.hasSummary?"当前记住 0 条消息 · 已生成摘要":"暂无历史记忆"
                                    }
                                }
                                LabelText {
                                    visible:!!store.botMemory?.hasSummary
                                    text:root.memoryExpanded?"收起摘要":"查看记忆摘要"
                                    color:Theme.accent;font.pixelSize:12
                                    TapHandler {onTapped:root.memoryExpanded=!root.memoryExpanded}
                                }
                                ScrollView {
                                    id:memorySummaryScroll
                                    visible:root.memoryExpanded && !!store.botMemory?.hasSummary
                                    Layout.fillWidth:true
                                    Layout.preferredHeight:Math.min(110,memorySummaryText.implicitHeight+8)
                                    Layout.maximumHeight:110
                                    clip:true;contentWidth:availableWidth
                                    ScrollBar.horizontal.policy:ScrollBar.AlwaysOff
                                    Text {
                                        id:memorySummaryText
                                        width:memorySummaryScroll.availableWidth
                                        text:store.botMemory?.summary||""
                                        wrapMode:Text.Wrap;color:Theme.textSecondary;font.pixelSize:12;font.family:Theme.fontUI
                                        textFormat:Text.PlainText
                                    }
                                }
                                RowLayout {
                                    visible:root.owner && !demoMode && !root.memoryClearConfirm
                                    Layout.fillWidth:true;spacing:8
                                    Action {
                                        text:"压缩记忆";secondary:true
                                        enabled:!(store.botMemory?.compacting||false) && Number(store.botMemory?.activeMessages||0)>=4
                                        opacity:enabled?1:0.5
                                        onClicked:store.compactBotMemory(current.targetId,root.person.id)
                                    }
                                    Action {
                                        text:"清空记忆";secondary:true
                                        onClicked:root.memoryClearConfirm=true
                                    }
                                }
                                ColumnLayout {
                                    visible:root.owner && !demoMode && root.memoryClearConfirm
                                    Layout.fillWidth:true;spacing:8
                                    LabelText {
                                        Layout.fillWidth:true;wrapMode:Text.Wrap;lineHeight:1.3
                                        text:"仅清空 AI 的上下文记忆，聊天记录会保留。"
                                        font.pixelSize:12;color:Theme.textSecondary
                                    }
                                    RowLayout {
                                        Layout.fillWidth:true;spacing:8
                                        Action {
                                            text:"确认清空";secondary:true;danger:true
                                            onClicked:{store.clearBotMemory(current.targetId,root.person.id);root.memoryClearConfirm=false}
                                        }
                                        Action {text:"取消";secondary:true;onClicked:root.memoryClearConfirm=false}
                                    }
                                }
                            }
                        }
                        Action {visible:!person?.isBot && (root.group || current?.targetId!==person?.userId);text:selfProfile?"编辑资料":"发起私聊";onClicked:{if(selfProfile)root.editProfile();else if(store.openPrivateChat(person.userId)){panel="";search.clear()}}}
                        Action {visible:!!person?.isBot && !privateAI;text:"在群里提问";onClicked:{composer.setTargetRole(person);panel=""}}
                        Action {visible:!!person?.isBot && root.owner && !demoMode;text:"更换 AI 头像";onClicked:root.pick("editBot")}
                        Action {visible:!!person?.isBot && root.owner && !demoMode && !!person.avatarUrl?.toString().startsWith("data:");secondary:true;text:"恢复服务商头像";onClicked:{
                            let sid=store.activeSessionId,bid=person.id
                            store.req("botAvatar",{gid:current.targetId,bid,avatar:"default"},d=>{
                                store.applyBots(sid,d.bots)
                                if(store.activeSessionId===sid)person=store.bots.find(b=>b.id===bid)
                            })
                        }}
                        Action {visible:!demoMode && !!current && (person?.isBot?(privateAI && root.owner):(!group && current.targetId===person?.userId));secondary:true;danger:true;text:privateAI?"删除私聊 AI":"删除会话";onClicked:root.confirmRemove(current)}
                        Action {visible:!!person?.isBot && !privateAI && root.owner && !demoMode;secondary:true;danger:true;text:"从群里移除";onClicked:{store.changeBot("removeBot",{bid:person.id});panel="info"}}
                        Action {visible:previousPanel!=="";text:"返回群资料";secondary:true;onClicked:panel=previousPanel}
                    }
                }
                ColumnLayout {
                    visible:panel==="info" && !!current
                    AvatarItem {
                        Layout.alignment:Qt.AlignHCenter;implicitWidth:72;implicitHeight:72;circle:true;isGroup:true
                        source:current?.avatarUrl||"";fallbackText:current?.avatarFallback||"";maskColor:Theme.sidebarSurface
                        TapHandler {enabled:root.owner && !demoMode;onTapped:root.pick("editGroup")}
                    }
                    RowLayout {
                        visible:!editingGroupName
                        LabelText {text:current?.title||"";font.pixelSize:18;font.bold:true;Layout.fillWidth:true}
                        Tool {
                            visible:root.owner && !demoMode;glyph:"edit";hint:"修改群名称"
                            onClicked:{renameGroupField.text=current?.title||"";editingGroupName=true;renameGroupField.forceActiveFocus();renameGroupField.selectAll()}
                        }
                    }
                    RowLayout {
                        visible:editingGroupName
                        Field {id:renameGroupField;maximumLength:24;placeholderText:"群名称";onAccepted:root.saveGroupName();Keys.onEscapePressed:root.editingGroupName=false}
                        Button {text:"保存";flat:true;enabled:!!renameGroupField.text.trim();palette.buttonText:Theme.accent;onClicked:root.saveGroupName()}
                        Tool {glyph:"close";hint:"取消";onClicked:root.editingGroupName=false}
                    }
                    ColumnLayout {
                        visible:root.owner && !demoMode
                        Layout.fillWidth:true;spacing:6
                        Action {secondary:true;text:"更换群头像";onClicked:root.pick("editGroup")}
                        Action {visible:!!current?.avatarUrl?.toString().startsWith("data:");secondary:true;text:"恢复默认头像";onClicked:{
                            let gid=current.targetId
                            store.req("groupAvatar",{gid,avatar:"default"},d=>{if(d.group)store.applyGroupInfo(d.group);store.notice="已恢复默认群头像"})
                        }}
                    }
                    RowLayout {
                        LabelText {text:"群号  "+(current?.targetId||"");color:Theme.textSecondary;Layout.fillWidth:true}
                        Tool {visible:!demoMode;glyph:"trash";hint:"删除会话";onClicked:root.confirmRemove(current)}
                        Tool {glyph:"copy";hint:"复制群号";onClicked:backend.copyToClipboard(current.targetId)}
                    }
                    RowLayout {
                        LabelText {text:"群成员 "+store.activeGroupMembers.length+"   ·   AI "+botList.length;Layout.fillWidth:true}
                        Button {visible:owner;text:"＋ 添加 AI";flat:true;palette.buttonText:Theme.accent;onClicked:root.newBot(false)}
                    }
                }
                ColumnLayout {
                    visible:panel==="bot";spacing:7
                    AvatarItem {Layout.alignment:Qt.AlignHCenter;implicitWidth:64;implicitHeight:64;circle:true;source:botAvatar.startsWith("data:")?botAvatar:Theme.providerPhoto(root.previewProvider(savedConfigs[botConfig.currentIndex-1]));maskColor:Theme.sidebarSurface;TapHandler{onTapped:root.pick("bot")}}
                    Action {text:"选择 AI 头像";secondary:true;onClicked:root.pick("bot")}
                    Field {id:botName;maximumLength:24;placeholderText:"名字，例如 小悠"}
                    RowLayout {
                        Choice {id:botConfig;Layout.fillWidth:true;model:["服务端默认 · DeepSeek"].concat(root.savedConfigs.map(c=>c.name))}
                        Action {visible:!demoMode;text:"配置";Layout.fillWidth:false;Layout.preferredWidth:56;secondary:true;onClicked:root.openConfigs(true)}
                    }
                    TextArea {id:prompt;Layout.fillWidth:true;Layout.preferredHeight:Math.min(120,root.height/6);clip:true;wrapMode:TextEdit.Wrap;placeholderText:"设定它的性格与说话方式（选填）";color:Theme.textPrimary;placeholderTextColor:Theme.textSecondary;background:Rectangle{radius:10;color:Theme.subtleSurface}}
                    LabelText {text:creatingPrivate?"每条文字消息和角色设定将发给模型服务商。":"全群可提问，调用使用群主的配置，回答全群可见。";wrapMode:Text.Wrap;Layout.fillWidth:true;font.pixelSize:12;color:Theme.textSecondary}
                    Action {text:creatingPrivate?"开始私聊":"添加到群聊";onClicked:{
                        if(!botName.text.trim()){warning="请填写 AI 名称";return}
                        if(demoMode){warning="请在联网模式添加";return}
                        let args={name:botName.text.trim(),prompt:prompt.text.trim(),avatar:botAvatar.startsWith("data:")?botAvatar:"default",cid:savedConfigs[botConfig.currentIndex-1]?.cid||""}
                        if(creatingPrivate)store.req("createPrivateBot",args,d=>{store.add(d.group,true);store.applyBots(store.activeSessionId,d.bots)})
                        else store.req("addBot",Object.assign({gid:current.targetId},args),d=>{panel="info";store.refreshGroup()})
                    }}
                }
                ListView {
                    visible:panel==="info";Layout.fillHeight:true;Layout.fillWidth:true;clip:true
                    model:panel==="info"?store.activeGroupMembers.concat(root.botList):[]
                    delegate:ItemDelegate {
                        width:ListView.view.width;height:52
                        contentItem:RowLayout {
                            AvatarItem {source:modelData.avatarUrl||"";fallbackText:modelData.name.slice(0,1);circle:true;maskColor:Theme.sidebarSurface}
                            LabelText {text:modelData.name;Layout.fillWidth:true}
                            LabelText {text:modelData.isBot?"AI":modelData.userId===current?.ownerId?"群主":"";font.pixelSize:12;color:Theme.accent}
                            Tool {
                                visible:!demoMode&&root.owner&&!modelData.isBot&&modelData.userId!==store.currentUserId
                                glyph:"trash";hint:"移出群聊";onClicked:membership.ask("kickMember",modelData)
                            }
                        }
                        onClicked:root.openPerson(modelData,"info")
                    }
                }
                Action {
                    visible:!demoMode&&root.panel==="info"&&root.group&&!root.privateAI
                    secondary:true;danger:true;text:root.owner?"解散群聊":"退出群聊"
                    onClicked:membership.ask(root.owner?"dissolveGroup":"leaveGroup",null)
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
