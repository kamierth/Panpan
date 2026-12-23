"""Test only on a disposable database. --live makes model calls via the server."""
import asyncio
import os
import secrets
import sys
from v2client import V2Client


async def main():
    url = os.getenv("RELAY_TEST_URL", "ws://127.0.0.1:8091/v2/ws")
    async with V2Client(url) as a, V2Client(url) as b:
        password = secrets.token_hex(12)
        async def register(client, name):
            return (await client.call("register", name=name, password=password, avatar="default"))["user"]["uid"]
        ua, ub = await register(a, "甲"), await register(b, "乙")
        await a.call("send", kind="dm", target=ub, text="在吗")
        for client, peer in ((b,ua),(a,ub)):
            rows=(await client.call("list"))["peers"]
            assert any(r["uid"]==peer and r["lastText"]=="在吗" and r["lastTs"]>0 for r in rows)
        await b.call("send",kind="dm",target=ua,text="在的")
        assert (await a.call("list"))["peers"][0]["lastText"]=="在的"
        print("PASS initial DM previews in both directions")
        row=(await b.call("list"))["peers"][0]
        assert row["unread"]==1
        older=row["lastMid"]
        await a.call("send",kind="dm",target=ub,text="第二条")
        async with V2Client(url) as again:
            await again.call("login",uid=ub,password=password)
            latest=(await again.call("list"))["peers"][0]
            assert latest["unread"]==2
            await again.call("markRead",kind="dm",target=ua,mid=older)
            assert (await again.call("list"))["peers"][0]["unread"]==1
            await again.call("markRead",kind="dm",target=ua,mid=latest["lastMid"])
            await again.call("markRead",kind="dm",target=ua,mid=older)
        assert (await b.call("list"))["peers"][0]["unread"]==0
        assert (await a.call("list"))["peers"][0]["unread"]==1
        print("PASS persistent unread and monotonic reads")
        await a.call("profile", name="新名字", avatar="user_02")
        assert await b.wait_push(lambda e:e["type"]=="profileChanged" and e["user"]["avatar"]=="user_02")
        assert (await b.call("history", kind="dm", target=ua))["messages"][0]["avatar"]=="user_02"
        print("PASS profile push and history")
        await b.call("hideSession",kind="dm",target=ua)
        assert not (await b.call("list"))["peers"]
        assert (await a.call("list"))["peers"]
        async with V2Client(url) as again:
            await again.call("login",uid=ub,password=password)
            assert not (await again.call("list"))["peers"]
            await again.call("restoreSession",kind="dm",target=ua)
            assert (await again.call("list"))["peers"][0]["unread"]==0
        await b.call("hideSession",kind="dm",target=ua)
        await a.call("send",kind="dm",target=ub,text="重新显示")
        assert (await b.call("list"))["peers"][0]["unread"]==1
        assert len((await b.call("history",kind="dm",target=ua))["messages"])==4
        print("PASS per-user DM removal, relogin, restore and new message")
        key = os.getenv("DEEPSEEK_API_KEY") if "--live" in sys.argv else secrets.token_hex(18)
        assert key
        config = dict(name="test", provider="deepseek", model="deepseek-flash", effort="none")
        resp = await a.call("saveConfig", key=key, **config)
        assert key not in str(resp)
        cid = resp["configs"][0]["cid"]
        await a.call("saveConfig", cid=cid, key="", **config)
        assert not (await b.call("configs"))["configs"]
        await b.expect_error("deleteConfig", cid=cid)
        bot = dict(name="小鱼", prompt="简单回答", avatar="default", cid=cid)
        await b.expect_error("createPrivateBot", **bot)
        await b.expect_error("testConfig", cid=cid, key="", **config)
        await a.expect_error("testConfig", cid=cid, key="", **dict(config, provider="openai"))
        if "--live" in sys.argv:
            await a.call("testConfig", cid=cid, key="", timeout=90, **config)
            print("PASS saved API connection test")
        custom=dict(config,provider="custom",baseUrl="https://api.example.com/v1")
        await a.expect_error("saveConfig",**dict(custom,baseUrl="http://localhost"),key="fake")
        result=await a.call("saveConfig",**custom,key="fake")
        saved=next(x for x in result["configs"] if x["provider"]=="custom")
        assert saved["baseUrl"]==custom["baseUrl"] and "key" not in saved
        for op in ("saveConfig","testConfig"):
            await a.expect_error(op,**dict(saved,baseUrl="https://other.example.com/v1"),key="")
        await a.call("deleteConfig",cid=saved["cid"])
        print("PASS config isolation and custom endpoint binding")
        private = await a.call("createPrivateBot", **bot)
        assert private["group"]["privateAI"]
        assert private["bots"][0]["provider"]=="deepseek"
        gid = private["group"]["gid"]
        for image in (True, False):
            error = await a.expect_error("beginFile", kind="group",target=gid,
                                         name="test.png" if image else "test.txt",size=32,image=image)
            assert "AI 私聊" in error
        print("PASS private AI rejects pictures and files")
        bid = private["bots"][0]["bid"]
        for op in ["join", "findGroup", "group", "bots"]:
            await b.expect_error(op, gid=gid)
        await b.expect_error("history", kind="group", target=gid)
        await a.expect_error("deleteConfig", cid=cid)
        await a.call("botAvatar", gid=gid, bid=bid, avatar="default")
        assert any(g["gid"]==gid and g["privateAI"] for g in (await a.call("list"))["groups"])
        print("PASS private bot access")
        if "--live" in sys.argv:
            r = await a.call("askBot", gid=gid, bid=bid, text="回复你好")
            assert key not in str(r) and "prompt" not in r and "cid" not in r
            reply = await a.wait_push(lambda e:e["type"]=="error" or e.get("message",{}).get("from")=="-"+bid, timeout=75)
            assert reply and reply["type"]=="message", str(reply)[:140]
            print("PASS configured live reply")
        await b.expect_error("renameBot",gid=gid,bid=bid,name="别人的")
        await b.expect_error("deletePrivateBot",gid=gid)
        await a.expect_error("hideSession",kind="group",target=gid)
        await a.expect_error("renameBot",gid=gid,bid=bid,name="  ")
        await a.expect_error("renameBot",gid=gid,bid=bid,name="长"*25)
        renamed=await a.call("renameBot",gid=gid,bid=bid,name="新名字")
        assert renamed["bots"][0]["displayName"]=="新名字"
        assert (await a.call("list"))["groups"][0]["name"]=="新名字"
        if "--live" in sys.argv:
            assert (await a.call("history",kind="group",target=gid))["messages"][-1]["name"]=="新名字"
        await a.call("deletePrivateBot",gid=gid)
        assert not (await a.call("list"))["groups"]
        await a.expect_error("history",kind="group",target=gid)
        await a.expect_error("bots",gid=gid)
        assert (await a.call("configs"))["configs"][0]["cid"]==cid
        print("PASS private AI rename, owner-only deletion, preserved config")
        group = (await a.call("create", name="群"))["group"]["gid"]
        await a.call("send",kind="group",target=group,text="入群前")
        await b.call("join", gid=group)
        assert (await b.call("list"))["groups"][0]["unread"]==0
        sent=await a.call("send",kind="group",target=group,text="入群后")
        await b.call("join", gid=group)
        assert (await b.call("list"))["groups"][0]["unread"]==1
        await b.expect_error("markRead",kind="group",target=group,mid=older)
        await b.call("markRead",kind="group",target=group,mid=sent["message"]["mid"])
        assert (await b.call("list"))["groups"][0]["unread"]==0
        print("PASS group read progress and membership")
        bid = (await a.call("addBot", gid=group, **bot))["bots"][0]["bid"]
        await b.expect_error("botAvatar", gid=group, bid=bid, avatar="default")
        await a.call("botAvatar", gid=group, bid=bid, avatar="default")
        assert private["bots"][0]["displayName"] == bot["name"]
        both = (await a.call("addBot",gid=group,**bot))["bots"]
        assert [x["displayName"] for x in both] == ["小鱼 #1","小鱼 #2"]
        await a.call("removeBot",gid=group,bid=bid)
        again = (await a.call("addBot",gid=group,**bot))["bots"]
        assert [x["displayName"] for x in again] == ["小鱼 #2","小鱼 #3"]
        if "--live" in sys.argv:
            target = again[1]["bid"]
            await b.call("askBot",gid=group,bid=target,text="回复你好")
            reply = await b.wait_message(lambda m:m["from"]=="-"+target, timeout=70)
            assert reply["message"]["name"]=="小鱼 #3"
            history=(await b.call("history",kind="group",target=group))["messages"]
            assert history[-2]["text"].startswith("@小鱼 #3 ") and history[-1]["name"]=="小鱼 #3"
        await b.call("send",kind="group",target=group,text="最新群消息")
        assert any(g["gid"]==group and g["lastText"]=="最新群消息" for g in (await a.call("list"))["groups"])
        print("PASS group bot ownership and persistent numbering")
        target=again[1]["bid"]
        await a.expect_error("deletePrivateBot",gid=group)
        await b.expect_error("renameBot",gid=group,bid=target,name="错")
        await a.call("renameBot",gid=group,bid=target,name="海星")
        rows=(await b.call("bots",gid=group))["bots"]
        assert [x["displayName"] for x in rows]==["小鱼 #2","海星 #3"]
        assert rows[1]["bid"]==target
        await b.call("hideSession",kind="group",target=group)
        assert not (await b.call("list"))["groups"]
        assert (await a.call("list"))["groups"][0]["gid"]==group
        assert len((await b.call("group",gid=group))["members"])==2
        await a.call("send",kind="group",target=group,text="仍是成员")
        assert (await b.call("list"))["groups"][0]["unread"]==1
        print("PASS group rename stable number, hide without leaving")


if __name__ == "__main__":
    asyncio.run(main())
