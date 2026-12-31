import QtQuick
import "../theme"

Item {
    id: s
    visible: false
    property bool authenticated: false
    property string resumeToken:""
    property bool reconnecting:false
    readonly property var failedSends:outbox.items.filter(x=>x.failed&&x.sid===activeSessionId)
    function retrySend(item){outbox.retry(item)}
    function dismissSend(item){outbox.items=outbox.items.filter(x=>x!==item)}
    DeliveryQueue {
        id:outbox
        ready:wire.connected&&!s.reconnecting
        onExpired:id=>{delete s.pending[id];generations.failed(id)}
        onDispatch:item=>{
            if(item.op==="upload"){
                const a=item.args
                item.due=Date.now()+120000
                if(wire.upload(a.url,a.kind,a.target,a.image,a.clientNonce))item.id=a.clientNonce
                return
            }
            let id=s.req(item.op,item.args,d=>{
                if(item.op==="askBot"){
                    if(d.duplicate)generations.failed(id)
                    else generations.acknowledged(id,d.message?.mid)
                }
                if(d.duplicate&&item.sid===s.activeSessionId)s.selectSession(item.sid)
            })
            item.id=id||""
            if(id&&item.op==="askBot")generations.requested(id,item.args.bid,item.label,item.sid)
        }
    }
    property real clockOffset:0
    property string currentUserId: ""
    property string currentUserName: ""
    property string currentUserAvatar: ""
    property string currentUserBio: ""
    property var sessions: []
    property string activeSessionId: ""
    property var activeSession: null
    property var peerOnline:null
    property string presenceId:""
    function refreshPresence(){
        if(presenceId)delete pending[presenceId]
        if(!authenticated||activeSession?.chatType!=="private")return
        let sid=activeSessionId
        presenceId=req("presence",{uid:activeSession.targetId},d=>{
            if(sid===activeSessionId)peerOnline=!!d.online
        })||""
    }
    onActiveSessionIdChanged:{peerOnline=null;Qt.callLater(refreshPresence)}
    Timer {
        interval:5000;repeat:true
        running:s.authenticated && s.activeSession?.chatType==="private"
        onTriggered:s.refreshPresence()
    }
    property var activeMessages: []
    property var activeGroupMembers: []
    property var bots: []
    property var configs: []
    property var botMemory: null
    property bool botMemoryLoading: false
    signal updatedProfile(var user)
    function updateFaces(uid,name,photo){
        for(let sid in inbox){
            inbox[sid]=inbox[sid].map(m=>m.senderId===uid?Object.assign({},m,{senderAvatarUrl:photo,senderName:name}):m)
        }
        activeMessages=inbox[activeSessionId]||[]
    }
    function profileChanged(u){
        let photo=avatar(u.avatar)
        if(u.uid===currentUserId){currentUserAvatar=photo;currentUserName=u.name}
        sessions=sessions.map(x=>x.sessionId==="dm_"+u.uid?Object.assign({},x,{avatarUrl:photo,title:u.name}):x)
        activeSession=sessions.find(x=>x.sessionId===activeSessionId)||null
        activeGroupMembers=activeGroupMembers.map(v=>v.userId===u.uid?person(u):v)
        updateFaces(u.uid,u.name,photo)
        updatedProfile(person(u))
    }
    function loadConfigs(){req("configs",{},r=>configs=r.configs)}
    function loadBotMemory(gid,bid){
        botMemoryLoading=true
        req("botMemory",{gid:String(gid),bid:String(bid)},d=>{botMemory=d.memory;botMemoryLoading=false})
    }
    function compactBotMemory(gid,bid){
        req("compactBot",{gid:String(gid),bid:String(bid)},d=>{if(d.memory)botMemory=d.memory;notice="已开始压缩 AI 记忆"})
    }
    function clearBotMemory(gid,bid){
        req("clearBotMemory",{gid:String(gid),bid:String(bid)},d=>{if(d.memory)botMemory=d.memory;notice="已清空 AI 上下文记忆（聊天记录已保留）"})
    }
    function applyBots(sid,list){
        let row=sessions.find(x=>x.sessionId===sid)
        if(!row)return
        if(row.privateAI && list.length){
            row.title=list[0].name
            row.avatarFallback=row.title.slice(0,1)
            row.avatarUrl=avatar(list[0].avatar,list[0].provider)
            if(activeSessionId===sid)activeSession=row
            sessions=sessions.slice()
        }
        if(sid!==activeSessionId)return
        bots=list.map(b=>({id:b.bid,model:b.model,baseName:b.name,name:b.displayName||b.name,avatar:"AI",avatarUrl:avatar(b.avatar,b.provider),prompt:"AI",isBot:true,color:"#458BD0",supportsVision:b.supportsVision!==false}))
        for(let b of bots)updateFaces("-"+b.id,b.name,b.avatarUrl)
    }
    property string notice: ""
    property var pending: ({})
    property var inbox: ({})
    property var awaitingSession: ({})
    property string transfer: ""
    GenerationStore {
        id: generations
        activeSessionId: s.activeSessionId
        authenticated: s.authenticated
    }
    readonly property var currentQuestions: generations.currentQuestions
    readonly property var activeStreams: generations.activeStreams
    readonly property bool aiThinking: currentQuestions.length>0
    readonly property string aiThinkingRole: [...new Set(currentQuestions.map(q=>q.name))].join("、")
    property var loading: ({})
    property bool loadFailed: false
    readonly property bool loadingHistory: !!loading.history
    signal entered()
    signal contact(var person)
    function req(op,args,done) {
        if(reconnecting&&op!=="resume"&&op!=="list")return
        if(!wire.connected){notice="服务未连接，请先启动服务";wire.open();return}
        let id=wire.request(op,args)
        if(id && done)pending[id]=done
        return id
    }
    function avatar(a,provider){if(a?.startsWith("provider:"))return Theme.providerPhoto(a.slice(9));if(provider&&!a?.startsWith("data:"))return Theme.providerPhoto(provider);return a && a.startsWith("data:image/jpeg;base64,")?a:Theme.defaultPhoto}
    function groupAvatar(a) {
        return a && a.startsWith("data:image/jpeg;base64,") ? a : ""
    }
    function applyGroupInfo(g) {
        if (!g || !g.gid) return
        let sid = "group_" + g.gid
        sessions = sessions.map(x => {
            if (x.sessionId !== sid) return x
            let next = Object.assign({}, x, {
                title: g.name,
                avatarFallback: g.name.slice(0, 1)
            })
            if (!x.privateAI) next.avatarUrl = groupAvatar(g.avatar)
            return next
        })
        activeSession = sessions.find(x => x.sessionId === activeSessionId) || null
    }
    function person(u){return {name:u.name,userId:u.uid,avatarUrl:avatar(u.avatar),isSelf:u.uid===currentUserId}}
    function auth(op,args){
        notice=""
        req(op,Object.assign({},args,{rememberSession:true}),d=>{
            resumeToken=d.token||""
            currentUserId=d.user.uid; currentUserName=d.user.name;currentUserAvatar=avatar(d.user.avatar)
            authenticated=true;loadConfigs()
            if(op==="register")notice="注册成功，个人号码 "+currentUserId+"，请记住此号码"
            req("list",{},r=>{
                for(let g of r.groups)add(g,false)
                for(let u of r.peers)add(u,false)
                enqueueAlerts(r.alerts)
                sessions=sessions.slice().sort((a,b)=>(b.lastMid||0)-(a.lastMid||0))
                if(sessions.length && !activeSession && !sessions[0].unread)selectSession(sessions[0].sessionId)
            })
        })
    }
    function add(v,focus){
        let g=!!v.gid, id=g?v.gid:v.uid, sid=(g?"group_":"dm_")+id
        let x=sessions.find(row=>row.sessionId===sid)
        if(!x){
            x={privateAI:!!v.privateAI,sessionId:sid,targetId:id,chatType:g?"group":"private",title:v.name,ownerId:v.owner||"",avatarUrl:g&&!v.privateAI?groupAvatar(v.avatar):avatar(v.avatar),avatarFallback:v.name.slice(0,1),unread:Number(v.unread||0),lastPreview:"",lastTime:"",subtitle:g?"群聊":"私聊"}
            sessions=sessions.concat([x])
            if(x.privateAI&&!focus)req("bots",{gid:id},d=>applyBots(sid,d.bots))
        }
        if(g&&!v.privateAI){x.title=v.name;x.avatarFallback=v.name.slice(0,1);x.avatarUrl=groupAvatar(v.avatar)}
        if(v.lastMid && Number(v.lastMid)>(x.lastMid||0)){
            x.lastMid=Number(v.lastMid)
            x.lastPreview=v.lastText
            x.lastTime=Qt.formatTime(new Date(Number(v.lastTs)),"HH:mm")
        }
        if(!g){x.title=v.name;x.avatarUrl=avatar(v.avatar)}
        if(focus){
            if(!x.privateAI)req("restoreSession",{kind:g?"group":"dm",target:id})
            selectSession(sid);entered()
        }
        return x
    }
    function removeSession(x){
        let sid=x.sessionId
        let args=x.privateAI?{gid:x.targetId}:{kind:x.chatType==="group"?"group":"dm",target:x.targetId}
        req(x.privateAI?"deletePrivateBot":"hideSession",args,()=>forgetSession(sid))
    }
    function forgetSession(sid){
            outbox.forget(sid)
            sessions=sessions.filter(r=>r.sessionId!==sid)
            delete inbox[sid]
            generations.forget(sid)
            if(activeSessionId===sid){
                activeSessionId="";activeSession=null;activeGroupMembers=[]
                cancelLoads();activeMessages=[];bots=[];botMemory=null;botMemoryLoading=false
            }
            entered()
    }
    function openPrivateChat(uid){
        if(uid===currentUserId){notice="这是你自己的号码";return false}
        req("user",{uid:uid},d=>add(d.user,true));return true
    }
    function showUser(uid){req("user",{uid:uid},d=>contact(person(d.user)))}
    // Only these read-only queries can be retried. Never replay sends or AI calls.
    function cancelLoads(){
        for(let op in loading)delete pending[loading[op].id]
        loading={};loadFailed=false
    }
    function loadSessionPart(op,args,done,attempt=0){
        if(loading[op])delete pending[loading[op].id]
        let id=req(op,args,done)
        if(!id){loadFailed=true;return}
        let next=Object.assign({},loading)
        next[op]={id,args,done,attempt,deadline:Date.now()+4000}
        loading=next
    }
    function settleLoad(op,id,failed){
        if(!loading[op] || loading[op].id!==id)return
        let next=Object.assign({},loading)
        delete next[op]
        loading=next
        if(failed)loadFailed=true
    }
    function checkLoads(now){
        let snapshot=loading
        for(let op in snapshot){
            let task=snapshot[op]
            if(now<task.deadline)continue
            if(!task.attempt)loadSessionPart(op,task.args,task.done,1)
            else {
                delete pending[task.id]
                settleLoad(op,task.id,true)
            }
        }
    }
    Timer {
        interval:500;repeat:true;running:Object.keys(s.loading).length>0
        onTriggered:s.checkLoads(Date.now())
    }
    function refreshGroup(){
        if(activeSession?.chatType!=="group")return
        let gid=activeSession.targetId,sid=activeSessionId
        loadSessionPart("group",{gid},d=>{if(d&&d.group)applyGroupInfo(d.group);if(sid===activeSessionId&&d&&d.members)activeGroupMembers=d.members.map(person)})
        loadSessionPart("bots",{gid},d=>applyBots(sid,d.bots))
    }
    function changeBot(op,params){
        let gid=activeSession.targetId,sid=activeSessionId
        req(op,Object.assign({gid},params),d=>{
            applyBots(sid,d.bots)
            if(op!=="bots") notice=op==="addBot"?"已添加群 AI":"已移除群 AI"
        })
    }
    function selectSession(sid){
        let x=sessions.find(r=>r.sessionId===sid)
        if(!x)return
        cancelLoads()
        if(activeSessionId!==sid){
            botMemory=null;botMemoryLoading=false;activeGroupMembers=[];bots=[]
        }
        activeSession=x;activeSessionId=sid
        activeMessages=inbox[sid]||[]
        if(activeMessages.length)markVisible()
        refreshGroup()
        loadSessionPart("history",{kind:x.chatType==="group"?"group":"dm",target:x.targetId},d=>{
            for(let m of d.messages)receive(m,false)
            for(let job of (d.generations||[]))generations.trackGeneration(job)
            if(activeSessionId===sid)markVisible()
        })
    }
    Connections {
        target: Qt.application
        function onStateChanged(){s.markVisible()}
    }
    function markVisible(){
        let sid=activeSessionId
        let x=sessions.find(r=>r.sessionId===sid)
        if(!x || !activeMessages.length || Qt.application.state!==Qt.ApplicationActive)return
        let mid=activeMessages[activeMessages.length-1].msgId
        if(Number(mid)<=Number(x.readMid||0)){
            if(x.unread>0 && Number(mid)>=Number(x.lastMid||0)){
                x.unread=0
                activeSession=x
                sessions=sessions.slice()
            }
            return
        }
        if(x.pendingRead)return
        x.pendingRead=true
        req("markRead",{kind:x.chatType==="group"?"group":"dm",target:x.targetId,mid:String(mid)},()=>{
            let cur=sessions.find(r=>r.sessionId===sid)
            if(!cur)return
            cur.pendingRead=false
            if(Number(mid)>Number(cur.readMid||0))cur.readMid=mid
            if(Number(cur.readMid||0)>=Number(cur.lastMid||0)){
                cur.unread=0
                if(activeSessionId===sid)activeSession=cur
                sessions=sessions.slice()
            }
            if(activeSessionId===sid)markVisible()
        })
    }
    function messageRow(m){
        let own=m.from===currentUserId
        let time=Qt.formatTime(new Date(Number(m.ts)),"HH:mm")
        let ai=Number(m.from)<0
        let sys=!!m.recalled||Number(m.from)===0
        return {questionMid:m.questionMid||"",botId:m.botId||"",asker:m.asker||"",stopped:!!m.stopped,ts:Number(m.ts),recalled:!!m.recalled,senderId:m.from,msgId:m.mid,senderName:m.name,senderAvatar:m.name.slice(0,1),senderAvatarUrl:avatar(m.avatar),senderColor:"#528cd5",msgKind:sys?"system":(ai?"ai":"human"),targetRole:"",msgTime:time,rawText:m.text,segments:[{type:"text",content:m.text}],isOwn:own,groupedWithPrev:false,groupedWithNext:false,quote:m.quote||null,file:m.file||null}
    }
    signal recalled(string mid)
    function applyRecall(mid,text,sender){
        if(sender===currentUserId)text="你撤回了一条消息"
        for(let sid in inbox){
            let list=inbox[sid]
            let changed=false
            let rows=list.map(r=>{
                if(r.msgId===mid){
                    changed=true
                    let notice=messageRow({mid,ts:r.ts,from:r.senderId,name:"系统",text,recalled:true})
                    if(sender===currentUserId&&r.isOwn&&!r.file)notice.editText=r.rawText
                    return notice
                }
                if(r.questionMid===mid){
                    changed=true
                    return Object.assign({},r,{questionMid:""})
                }
                if(r.quote?.mid===mid){
                    changed=true
                    return Object.assign({},r,{quote:null})
                }
                return r
            })
            if(changed){
                inbox[sid]=rows
                if(activeSessionId===sid)activeMessages=rows
            }
        }
        for(let x of sessions)if(String(x.lastMid)===mid)x.lastPreview=text
        sessions=sessions.slice()
        recalled(mid)
    }
    function receive(m,push){
        let dm=m.kind==="dm", own=m.from===currentUserId
        let target=dm?(own?m.target:m.from):m.target
        let sid=(dm?"dm_":"group_")+target
        let x=sessions.find(r=>r.sessionId===sid)
        if(!x&&push){
            // A new message can bring back a previously hidden conversation.
            if(awaitingSession[sid]){
                awaitingSession[sid].push(m)
                return
            }
            awaitingSession[sid]=[]
            req("list",{},r=>{
                let buffered=awaitingSession[sid]||[]
                delete awaitingSession[sid]
                let entry=dm?r.peers.find(u=>u.uid===target):r.groups.find(g=>g.gid===target)
                if(entry&&!sessions.some(v=>v.sessionId===sid)){
                    let fresh=add(entry,false)
                    sessions=[fresh].concat(sessions.filter(v=>v!==fresh))
                    for(let next of buffered)if(Number(next.mid)>fresh.lastMid)receive(next,true)
                }
            })
            return
        }
        if(!x)return
        let list=inbox[sid]||[]
        if(list.some(row=>row.msgId===m.mid))return
        let row=messageRow(m)
        let sys=row.msgKind==="system",ai=row.msgKind==="ai"
        list=list.concat([row]).sort((a,b)=>Number(a.msgId)-Number(b.msgId)).slice(-500)
        inbox[sid]=list
        if(activeSessionId===sid)activeMessages=list
        if(push&&!own&&!sys&&(activeSessionId!==sid||Qt.application.state!==Qt.ApplicationActive))x.unread++
        let last=list[list.length-1]
        if(Number(last.msgId)>=(x.lastMid||0)){
            x.lastMid=Number(last.msgId)
            x.lastPreview=last.rawText
            x.lastTime=last.msgTime
        }
        if(push&&!own&&!sys&&activeSessionId===sid)markVisible()
        sessions=push?[x].concat(sessions.filter(v=>v!==x)):sessions.slice()
        if(ai&&!sys&&push&&!m.questionMid)generations.finishQuestion(sid,String(-Number(m.from)),m.questionMid)
    }
    function sendCaption(a){
        let args={kind:a.kind,target:a.target,text:a.text}
        if(a.replyTo)args.replyTo=String(a.replyTo)
        outbox.add(a.kind+"_"+a.target,"send",args,a.text)
    }
    function queueUpload(url,image,text,role,replyTo){
        if(!activeSession)return
        const target=activeSession.targetId
        const bid=activeSession.privateAI?bots[0]?.id:role
        if(activeSession.privateAI&&!bid){notice="AI 加载中";return}
        const args={url,image,target,kind:activeSession.chatType==="group"?"group":"dm",text,bid,replyTo,
                    name:bots.find(b=>b.id===bid)?.name||"AI"}
        outbox.add(activeSessionId,"upload",args,(image?"图片":"文件")+" "+String(url).split("/").pop())
    }
    function generate(args,name){
        outbox.add("group_"+args.gid,"askBot",args,name)
    }
    function sendMessage(text,id,imageFid,replyTo){
        if(!activeSession)return
        text=text||""
        imageFid=imageFid||""
        if(!text.trim() && !imageFid)return
        let target=activeSession.targetId
        if(activeSession.privateAI){
            if(!bots.length){notice="AI 加载中";return}
            id=bots[0].id
        }
        if(id){
            let name=bots.find(b=>b.id===id)?.name||"AI"
            let args={gid:target,bid:id,text}
            if(replyTo)args.replyTo=String(replyTo)
            if(imageFid)args.imageFid=String(imageFid)
            generate(args,name)
        }else {
            let args={target,kind:activeSession.chatType==="group"?"group":"dm",text}
            if(replyTo)args.replyTo=String(replyTo)
            outbox.add(activeSessionId,"send",args,text)
        }
    }
    function clearActiveMessages(){inbox[activeSessionId]=[];activeMessages=[]}
    function reset(){
        alertTimer.stop();groupAlerts=[]
        reconnecting=false;resumeToken="";outbox.items=[]
        authenticated=false;currentUserId="";currentUserName="";currentUserAvatar=""
        configs=[];sessions=[];activeSession=null;activeSessionId="";activeMessages=[];activeGroupMembers=[];bots=[];inbox={};awaitingSession={};cancelLoads();pending={};generations.reset();transfer="";botMemory=null;botMemoryLoading=false
    }
    function logout(){
        if(resumeToken&&wire.connected&&!reconnecting)req("logout",{token:resumeToken})
        reset();wire.close()
    }
    property var groupAlerts:[]
    function enqueueAlerts(alerts){
        if(!alerts?.length)return
        groupAlerts=groupAlerts.concat(alerts.filter(a=>!a.stamp||
            !groupAlerts.some(old=>old.gid===a.gid&&old.stamp===a.stamp)))
        if(!alertTimer.running)showAlert()
    }
    function showAlert(){
        if(!groupAlerts.length)return
        const a=groupAlerts[0]
        groupAlerts=groupAlerts.slice(1)
        const name="「"+(a.groupName||a.gid)+"」"
        notice=a.action==="dissolveGroup"?name+"已解散":a.action==="leaveGroup"?"已退出群聊"+name:"你已被移出群聊"+name
        if(a.stamp)req("ackGroupAlert",{gid:a.gid,stamp:a.stamp})
        alertTimer.start()
    }
    Timer {id:alertTimer;interval:4400;onTriggered:s.showAlert()}
    function recover(){
        req("resume",{token:resumeToken},d=>{
            if(!authenticated||d.user.uid!==currentUserId){reset();return}
            currentUserName=d.user.name
            currentUserAvatar=avatar(d.user.avatar)
            req("list",{},r=>{
                const previous=activeSessionId
                reconnecting=false
                sessions=[];inbox={};activeMessages=[];bots=[];activeGroupMembers=[]
                for(let g of r.groups)add(g,false)
                for(let peer of r.peers)add(peer,false)
                sessions=sessions.slice().sort((a,b)=>(b.lastMid||0)-(a.lastMid||0))
                outbox.items=outbox.items.filter(item=>sessions.some(row=>row.sessionId===item.sid))
                if(sessions.some(v=>v.sessionId===previous))selectSession(previous)
                else {activeSessionId="";activeSession=null}
                loadConfigs()
                refreshPresence()
                notice="已重新连接";transfer="";enqueueAlerts(r.alerts)
            })
        })
    }
    Timer {
        // A responsive socket may still have lost the resume or list reply.
        interval:15000
        running:s.reconnecting&&wire.connected
        onTriggered:wire.close()
    }
    Timer {
        id: retry
        interval: 2000
        repeat: true
        running: !demoMode && !wire.connected
        onTriggered: wire.open()
    }
    Component.onCompleted:if(!demoMode)wire.open()
    Connections {
        target:wire
        function onConnectedChanged(){
            if(wire.connected){
                s.notice="";s.transfer=""
                if(s.reconnecting)s.recover()
            }
            else if(!demoMode){
                if(s.authenticated&&s.resumeToken){
                    // Unacknowledged alerts will be delivered again with the refreshed list.
                    alertTimer.stop();s.groupAlerts=[]
                    s.reconnecting=true
                    outbox.offline();generations.reset()
                    s.cancelLoads();s.pending={};s.awaitingSession={}
                    for(let row of s.sessions)row.pendingRead=false
                    return
                }
                let wasAuthenticated=s.authenticated
                s.reset()
                s.notice=wasAuthenticated?"已断开，请重新登录":""
            }
        }
        function onProblem(text){s.notice=text;s.transfer=""}
        function onProgress(text){s.transfer=text}
        function onFrame(msg){
            if(msg.serverTime)s.clockOffset=Number(msg.serverTime)-Date.now()
            if(msg.type==="uploadAck"){
                const a=outbox.items.find(x=>x.id===msg.id)?.args
                outbox.acknowledge(msg.id,msg.ok)
                if(!a||!msg.ok)return
                if(a.bid){
                    const question={gid:a.target,bid:a.bid,text:a.text||"",imageFid:String(msg.fid)}
                    if(a.replyTo)question.replyTo=String(a.replyTo)
                    s.generate(question,a.name)
                }else if(a.text)s.sendCaption(a)
                return
            }
            if(msg.type==="membershipChanged"){
                let sid="group_"+msg.gid
                if(msg.removed.includes(s.currentUserId)){
                    s.forgetSession(sid)
                    s.enqueueAlerts([msg])
                }else if(s.activeSessionId===sid)s.refreshGroup()
                return
            }
            if(msg.type==="profileChanged"){s.profileChanged(msg.user);return}
            if(msg.type==="groupChanged"){
                if(s.activeSession?.chatType==="group" && s.activeSession.targetId===msg.gid)s.refreshGroup()
                else if(s.sessions.some(x=>x.privateAI && x.targetId===msg.gid))
                    s.req("bots",{gid:msg.gid},d=>s.applyBots("group_"+msg.gid,d.bots))
                else if(s.sessions.some(x=>x.chatType==="group" && !x.privateAI && x.targetId===msg.gid))
                    s.req("group",{gid:msg.gid},d=>{if(d&&d.group)s.applyGroupInfo(d.group)})
                return
            }
            if(msg.type==="botMemoryChanged"){
                if(s.botMemory && ((String(s.botMemory.gid)===String(msg.gid) && String(s.botMemory.bid)===String(msg.bid)) || (s.activeSessionId==="group_"+msg.gid && String(s.botMemory.bid)===String(msg.bid))))
                    s.loadBotMemory(msg.gid,msg.bid)
                return
            }
            if(msg.type==="recalled"){s.applyRecall(msg.mid,msg.text,msg.actor===msg.sender?msg.sender:"");return}
            if(msg.type==="botStarted"){generations.trackGeneration(msg);return}
            if(msg.type==="botDelta"){generations.appendDelta(msg);return}
            if(msg.type==="botStreamEnd"){generations.complete(msg.questionMid);return}
            if(msg.type==="message"){generations.complete(msg.message.questionMid);s.receive(msg.message,true);return}
            let cb=s.pending[msg.id];delete s.pending[msg.id]
            outbox.acknowledge(msg.id,msg.type==="ok")
            if(msg.type==="error"&&s.reconnecting&&(msg.op==="resume"||msg.op==="list")){
                s.reset();s.notice=msg.message;return
            }
            s.settleLoad(msg.op,msg.id,msg.type==="error")
            if(msg.op==="searchMessages"&&cb&&msg.type==="error"){cb({error:msg.message});return}
            if(msg.op==="testConfig"&&cb){cb(msg.type==="error"?msg.message:"");return}
            if(msg.type==="error"){
                if(msg.op==="markRead")for(let row of s.sessions)row.pendingRead=false
                if(msg.op==="askBot"){
                    let q=generations.failed(msg.id)
                    if(q && q.sid!==s.activeSessionId)return
                }
                s.notice=msg.message;return
            }
            if(cb)cb(msg.data)
        }
    }
}
