import QtQuick

// Window-local outbox. The same nonce is used for all attempts, even after reconnect.
Item {
    id: queue
    visible: false
    required property bool ready
    property var items: []
    signal dispatch(var item)
    signal expired(string requestId)
    function add(sid,op,args,label) {
        const nonce=Date.now().toString(36)+"-"+Math.random().toString(36).slice(2)+"-"+Math.random().toString(36).slice(2)
        const item={sid,op,args:Object.assign({},args,{clientNonce:nonce}),label,attempt:0,id:"",failed:false,due:0}
        items=items.concat([item])
        attempt(item)
    }
    function attempt(item){
        if(!ready||item.id||item.failed)return
        item.attempt++
        item.due=Date.now()+15000
        dispatch(item)
        if(!item.id)fail(item)
    }
    function fail(item){
        if(item.id)expired(item.id)
        item.id=""
        item.due=Date.now()+1000
        item.failed=item.attempt>=2
        items=items.slice()
    }
    function acknowledge(id,ok){
        if(!id)return
        let item=items.find(x=>x.id===id)
        if(!item)return
        if(ok)items=items.filter(x=>x!==item)
        else fail(item)
    }
    function retry(item){
        if(!ready)return
        item.failed=false;item.attempt=1
        items=items.slice()
        attempt(item)
    }
    function forget(sid){items=items.filter(x=>x.sid!==sid)}
    function offline(){
        for(let item of items.slice())if(item.id)fail(item)
    }
    Timer {
        interval:250;repeat:true;running:queue.ready&&queue.items.length>0
        onTriggered:{
            for(let item of queue.items.slice()){
                if(item.failed||item.due>Date.now())continue
                if(item.id)queue.fail(item)
                else queue.attempt(item)
            }
        }
    }
}
