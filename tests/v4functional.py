"""Test only on a disposable database. --live makes one model call via the server."""
import asyncio
import os
import secrets
import sys
from v2client import V2Client


async def main():
    url = os.getenv("RELAY_TEST_URL", "ws://127.0.0.1:8091/v2/ws")
    async with V2Client(url) as a, V2Client(url) as b:
        async def register(client, name):
            return (await client.call("register", name=name, password=secrets.token_hex(12), avatar="default"))["user"]["uid"]
        ua, ub = await register(a, "甲"), await register(b, "乙")
        await a.call("send", kind="dm", target=ub, text="在吗")
        await a.call("profile", name="新名字", avatar="user_02")
        assert await b.wait_push(lambda e:e["type"]=="profileChanged" and e["user"]["avatar"]=="user_02")
        assert (await b.call("history", kind="dm", target=ua))["messages"][0]["avatar"]=="user_02"
        print("PASS profile push and history")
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
        print("PASS config isolation")
        private = await a.call("createPrivateBot", **bot)
        assert private["group"]["privateAI"]
        assert private["bots"][0]["provider"]=="deepseek"
        gid = private["group"]["gid"]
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
        group = (await a.call("create", name="群"))["group"]["gid"]
        await b.call("join", gid=group)
        bid = (await a.call("addBot", gid=group, **bot))["bots"][0]["bid"]
        await b.expect_error("botAvatar", gid=group, bid=bid, avatar="default")
        await a.call("botAvatar", gid=group, bid=bid, avatar="default")
        print("PASS group bot ownership")


if __name__ == "__main__":
    asyncio.run(main())
