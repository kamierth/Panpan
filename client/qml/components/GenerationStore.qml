import QtQuick

// Only generation state lives here. LiveStore owns the socket and durable messages.
Item {
    id: state
    visible: false
    required property string activeSessionId
    required property bool authenticated
    onActiveSessionIdChanged: refreshStreams()

    function reset() {
        paintStream.stop()
        questions=[]
        drafts={}
        activeStreams=[]
    }
    function forget(sid) {
        questions=questions.filter(q=>q.sid!==sid)
        for(let key in drafts)if(drafts[key].sid===sid)delete drafts[key]
        refreshStreams()
    }
    function requested(requestId,bid,name) {
        questions=questions.concat([{requestId,sid:activeSessionId,bid:String(bid),name,until:Date.now()+125000}])
    }
    function acknowledged(requestId,mid) {
        if(mid)questions=questions.map(v=>v.requestId===requestId?Object.assign({},v,{mid}):v)
    }
    function failed(id) {
        let q=questions.find(v=>v.requestId===id)
        questions=questions.filter(v=>v.requestId!==id)
        if(q?.mid)endStream(q.mid)
        return q
    }
    function complete(mid) {
        if(!mid)return
        questions=questions.filter(q=>q.mid!==mid)
        endStream(mid)
    }
    // askBot's OK acknowledges the question. A later push (or error) ends the wait.
    property var questions: []
    // Keep partial output outside history, unread counts and conversation previews.
    property var drafts: ({})
    property var activeStreams: []
    function refreshStreams(){
        activeStreams=Object.values(drafts).filter(d=>d.sid===activeSessionId)
            .map(d=>({bid:d.bid,mid:d.mid,text:d.text}))
    }
    function appendDelta(msg){
        let key=msg.questionMid
        if(!drafts[key])drafts[key]={sid:"group_"+msg.gid,bid:msg.bid,mid:key,text:"",until:Date.now()+130000}
        let d=drafts[key]
        d.text+=msg.text
        if(d.sid===activeSessionId&&!paintStream.running)paintStream.start()
    }
    function endStream(key){
        if(!key||!drafts[key])return
        delete drafts[key]
        refreshStreams()
    }
    Timer {id:paintStream;interval:55;onTriggered:state.refreshStreams()}
    readonly property var currentQuestions: questions.filter(q=>q.sid===activeSessionId)
    function finishQuestion(sid,bid,mid){
        let q=questions.find(v=>v.sid===sid && v.bid===bid && (!mid||v.mid===mid))
        if(q)questions=questions.filter(v=>v!==q)
    }
    function trackGeneration(info){
        if(questions.some(q=>q.mid===info.mid))return
        questions=questions.concat([{sid:"group_"+info.gid,mid:info.mid,bid:info.bid,name:info.name,until:Date.now()+125000}])
    }
    Timer {
        interval:1000;repeat:true;running:state.authenticated
        onTriggered:{
            let now=Date.now()
            for(let key in state.drafts)if(state.drafts[key].until<=now)state.endStream(key)
            if(state.questions.some(q=>q.until<=now))state.questions=state.questions.filter(q=>q.until>now)
        }
    }
}
