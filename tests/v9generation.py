"""Run only against the isolated test server with a streaming mock provider."""
import asyncio
import secrets
from v2client import V2Client

URL = "ws://127.0.0.1:8091/v2/ws"


async def run():
    async with V2Client(URL) as owner, V2Client(URL) as asker, V2Client(URL) as other:
        for client in (owner, asker, other):
            await client.call("register",name=secrets.token_hex(4),password=secrets.token_hex(14),avatar="default")
        gid = (await owner.call("create", name="AI验收"))["group"]["gid"]
        for client in (asker,other):
            await client.call("join",gid=gid)
        bid = (await owner.call("addBot",gid=gid,name="小青",avatar="default",prompt="原设定"))["bots"][0]["bid"]
        group = dict(kind="group",target=gid)
        args = dict(gid=gid,bid=bid)
        before = (await asker.call("send",**group,text="Before123"))["message"]["mid"]
        data = await asker.call("askBot",**args,text="Question123",clientNonce="question")
        repeated = await asker.call("askBot",**args,text="Question123",clientNonce="question")
        assert repeated["duplicate"] and repeated["mid"] == data["message"]["mid"]
        mid = data["message"]["mid"]
        async def answer(client, q):
            f = await client.wait_push(lambda e:e.get("message",{}).get("questionMid")==q,timeout=4)
            assert f, "missing bot answer"
            return f["message"]
        assert await owner.wait_push(lambda e:e.get("type")=="botStarted" and e.get("mid")==mid,timeout=3)
        assert await owner.wait_push(lambda e:e.get("type")=="botDelta",timeout=3)
        await other.expect_error("stopBot",questionMid=mid)
        await owner.call("stopBot",questionMid=mid)
        first = await answer(asker,mid)
        assert first["stopped"] and first["text"]=="你好", first
        await other.expect_error("askBot",**args,retryMid=mid)
        await owner.call("send",**group,text="Later456")
        await owner.call("askBot",**args,retryMid=mid)
        await asker.expect_error("askBot",**args,retryMid=mid)
        second = await answer(asker,mid)
        assert not second["stopped"]
        assert "Before123" in second["text"] and "Question123" in second["text"] and "Later456" not in second["text"]
        history=(await other.call("history",**group))["messages"]
        history=[m for m in history if m["from"]!="0"]
        assert len(history)==5 and history[2]["stopped"] and history[-1]["asker"]==history[1]["from"]
        print("PASS stop preserves partial response, authorization, original context and append")
        await asker.call("recall",mid=before)
        await asker.call("askBot",**args,retryMid=mid)
        third=await answer(asker,mid)
        assert "Before123" not in third["text"] and "Later456" not in third["text"]
        await asker.call("recall",mid=mid)
        await owner.expect_error("askBot",**args,retryMid=mid)
        print("PASS recall excludes context and prevents retry of recalled question")
        private=await asker.call("createPrivateBot",name="小蓝",avatar="default",prompt="")
        args=dict(gid=private["group"]["gid"],bid=private["bots"][0]["bid"])
        mid=(await asker.call("askBot",**args,text="private"))["message"]["mid"]
        await asker.call("stopBot",questionMid=mid)
        assert (await answer(asker,mid))["stopped"]
        await asker.call("askBot",**args,retryMid=mid)
        assert not (await answer(asker,mid))["stopped"]
        print("PASS immediate stop and private retry")


if __name__=="__main__":
    asyncio.run(run())
