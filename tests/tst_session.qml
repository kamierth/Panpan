import QtQuick
import QtTest
import "../client/qml/components"

Item {
    property bool demoMode:false
    QtObject {
        id:wire
        property bool connected:true
        property int seq:0
        signal frame(var msg)
        signal problem(string text)
        signal progress(string text)
        function open(){}
        property var sent:[]
        function request(op,args){sent.push({op,args,id:String(++seq)});return String(seq)}
        function upload(url,kind,target,image,nonce){sent.push({op:"upload",nonce});return true}
        function reply(op,id,data){frame({id,op,type:"ok",data})}
    }
    LiveStore {id:live}
    TestCase {
        name:"Session"
        when:windowShown
        function init(){
            live.reset()
            live.currentUserId="1"
            live.add({gid:"9",name:"私聊",privateAI:true},false)
            live.add({gid:"10",name:"闲聊群"},false)
            live.selectSession("group_9")
            live.applyBots("group_9",[{bid:"4",name:"Deep seek PRO"}])
        }
        function test_groupAlerts(){
            const a={gid:"10",stamp:"21",groupName:"测试",action:"kickMember"}
            const b={gid:"11",stamp:"22",groupName:"另一个群",action:"dissolveGroup"}
            wire.sent=[]
            live.enqueueAlerts([a,b])
            compare(live.notice,"你已被移出群聊「测试」")
            compare(wire.sent[0].op,"ackGroupAlert")
            live.enqueueAlerts([b])
            compare(live.groupAlerts.length,1)
            live.showAlert()
            compare(live.notice,"「另一个群」已解散")
            compare(wire.sent[1].args.stamp,"22")
        }
        function test_delivery(){
            live.selectSession("group_10")
            wire.sent=[]
            live.sendMessage("原文","")
            const first=wire.sent[0]
            wire.frame({id:first.id,op:"send",type:"error",message:"测试"})
            tryVerify(()=>wire.sent.filter(x=>x.op==="send").length===2,3000)
            let second=wire.sent.filter(x=>x.op==="send")[1]
            compare(second.args.clientNonce,first.args.clientNonce)
            wire.frame({id:second.id,op:"send",type:"error",message:"测试"})
            compare(live.failedSends.length,1)
            live.retrySend(live.failedSends[0])
            let last=wire.sent[wire.sent.length-1]
            compare(last.args.clientNonce,first.args.clientNonce)
            wire.reply("send",last.id,{})
            compare(live.failedSends.length,0)
        }
        function test_resume(){
            live.authenticated=true;live.resumeToken="token"
            live.selectSession("group_10")
            wire.sent=[]
            live.sendMessage("测试断线","")
            let nonce=wire.sent[0].args.clientNonce
            wire.connected=false
            verify(live.reconnecting)
            wire.connected=true
            compare(wire.sent[1].op,"resume")
            wire.reply("resume",wire.sent[1].id,{user:{uid:"1",name:"当前用户"}})
            wire.reply("list",wire.sent[2].id,{groups:[{gid:"10",name:"测试"}],peers:[]})
            verify(!live.reconnecting)
            compare(live.activeSessionId,"group_10")
            tryVerify(()=>wire.sent.filter(x=>x.op==="send").length===2,3000)
            compare(wire.sent.filter(x=>x.op==="send")[1].args.clientNonce,nonce)
            wire.frame({type:"membershipChanged",gid:"10",action:"kickMember",removed:["1"]})
            compare(live.activeSessionId,"")
        }
        function test_uploadRetry(){
            wire.sent=[]
            live.queueUpload("file:///one.png",true,"问题","","")
            let nonce=wire.sent[0].nonce
            wire.frame({type:"uploadAck",id:nonce,ok:false})
            tryVerify(()=>wire.sent.length>=2,3000)
            compare(wire.sent[1].nonce,nonce)
            wire.frame({type:"uploadAck",id:nonce,ok:false})
            compare(live.failedSends.length,1)
            live.retrySend(live.failedSends[0])
            compare(wire.sent[2].nonce,nonce)
            wire.frame({type:"uploadAck",id:nonce,ok:true,fid:"12"})
            wire.frame({type:"uploadAck",id:nonce,ok:true,fid:"12"})
            compare(wire.sent.filter(x=>x.op==="askBot").length,1)
        }
        function test_imageTarget(){
            wire.sent=[]
            live.queueUpload("file:///photo.png",true,"图片问题","","")
            live.selectSession("group_10")
            wire.frame({type:"uploadAck",id:wire.sent[0].nonce,ok:true,fid:"21"})
            let args=wire.sent.find(x=>x.op==="askBot").args
            compare(args.gid,"9")
            compare(args.bid,"4")
            compare(args.imageFid,"21")
        }
        function test_stream(){
            live.sendMessage("问题","")
            wire.reply("askBot",String(wire.seq),{message:{mid:"42"}})
            let frame={type:"botDelta",gid:"9",bid:"4",questionMid:"42",text:"你好"}
            wire.frame(frame)
            tryVerify(()=>live.activeStreams.length===1)
            compare(live.activeStreams[0].text,"你好")
            live.selectSession("group_10")
            wire.frame(Object.assign({},frame,{text:"世界"}))
            compare(live.activeStreams.length,0)
            live.selectSession("group_9")
            compare(live.activeStreams[0].text,"你好世界")
            wire.frame({type:"message",message:{from:"-4",name:"Deep seek PRO",mid:"43",questionMid:"42",text:"你好世界",kind:"group",target:"9",ts:45}})
            compare(live.activeMessages.length,1)
            compare(live.activeStreams.length,0)
            verify(!live.aiThinking)
        }
        function test_recall(){
            const item={mid:"21",kind:"group",target:"9",from:"1",name:"小青",ts:Date.now(),text:"重新编辑测试"}
            live.receive(item,false)
            live.receive(Object.assign({},item,{mid:"22",text:"引用",quote:{mid:"21",text:item.text}}),false)
            wire.frame({type:"recalled",mid:"21",actor:"1",sender:"1",text:"小青撤回了一条消息"})
            compare(live.activeMessages[0].msgKind,"system")
            compare(live.activeMessages[0].editText,item.text)
            compare(live.activeMessages[1].quote,null)
            wire.frame({type:"recalled",mid:"22",actor:"2",sender:"1",text:"群主撤回了小青的一条消息"})
            verify(!live.activeMessages[1].editText)
            compare(live.activeMessages[1].rawText,"群主撤回了小青的一条消息")
        }
        function test_switch(){
            live.sendMessage("问题","")
            let ask=String(wire.seq)
            wire.reply("askBot",ask,{})
            compare(live.aiThinkingRole,"Deep seek PRO")
            live.selectSession("group_10")
            verify(!live.aiThinking)
            let group=live.loading.group.id, history=live.loading.history.id
            live.applyBots("group_10",[{bid:"5",name:"小鱼"}])
            live.sendMessage("第二个问题","5")
            let second=String(wire.seq)
            wire.reply("history",history,{messages:[{from:"2",name:"A",mid:"8",text:"hello",kind:"group",target:"10",ts:42}]})
            wire.reply("group",group,{members:[{uid:"2",name:"A"}]})
            compare(live.activeGroupMembers.length,1)
            compare(live.activeMessages[0].rawText,"hello")
            wire.frame({type:"message",message:{from:"-4",name:"Deep seek PRO",mid:"9",text:"回复",kind:"group",target:"9",ts:44}})
            compare(live.aiThinkingRole,"小鱼")
            compare(live.activeMessages.length,1)
            wire.frame({type:"error",op:"askBot",id:second,message:"超时"})
            verify(!live.aiThinking)
            live.selectSession("group_9")
            verify(!live.aiThinking)
            compare(live.activeMessages[0].rawText,"回复")
        }
        function test_retry(){
            let old=live.loading.history.id
            live.selectSession("group_10")
            live.checkLoads(Date.now()+5000)
            verify(live.loading.history.attempt===1)
            wire.reply("history",old,{messages:[]})
            verify(live.loadingHistory)
            live.checkLoads(Date.now()+10000)
            verify(live.loadFailed&&!live.loadingHistory)
            live.selectSession("group_10")
            wire.reply("history",live.loading.history.id,{messages:[]})
            verify(!live.loadingHistory&&!live.loadFailed)
        }
    }
}
