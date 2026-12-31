"""Run against the isolated test server only."""
import asyncio
import secrets
from v2client import V2Client

URL = "ws://127.0.0.1:8091/v2/ws"


async def register(c, name):
    return await c.call("register", name=name, password=secrets.token_hex(12),
                        avatar="default", rememberSession=True)


async def run():
    async with V2Client(URL) as original:
        auth = await register(original, "群主")
    token, owner = auth["token"], auth["user"]["uid"]
    async with V2Client(URL) as a, V2Client(URL) as b:
        await a.expect_error("resume", token="expired")
        assert (await a.call("resume", token=token))["user"]["uid"] == owner
        member = (await register(b, "成员"))["user"]["uid"]
        gid = (await a.call("create", name="群管理"))["group"]["gid"]
        await b.call("join", gid=gid)
        group = dict(kind="group", target=gid)
        send = dict(**group, text="投递测试", clientNonce="same")
        mid = (await a.call("send", **send))["message"]["mid"]
        assert (await a.call("send", **send))["duplicate"]
        assert (await b.call("send", **send))["message"]["mid"] != mid
        await b.call("join", gid=gid)
        rows = (await a.call("history", **group))["messages"]
        assert len(rows) == 3 and rows[0]["text"] == "「成员」加入了群聊"
        params = dict(**group, name="qa.txt", size=3, image=False, clientNonce="file")
        for _ in range(10):
            fid = (await a.call("beginFile", **params))["fid"]
        await a.call("partFile", fid=fid, index=0, chunk="YWJj")
        await a.call("finishFile", fid=fid, clientNonce="file")
        assert (await a.call("finishFile", fid=fid, clientNonce="file"))["fid"] == fid
        assert (await a.call("beginFile", **params))["duplicate"]
        await b.expect_error("kickMember", gid=gid, uid=owner)
        await b.expect_error("dissolveGroup", gid=gid)
        await a.expect_error("leaveGroup", gid=gid)
        await a.expect_error("kickMember", gid=gid, uid=owner)
        await a.call("kickMember", gid=gid, uid=member)
        event = await b.wait_push(lambda f: f.get("type") == "membershipChanged")
        assert event["removed"] == [member] and "_notice" not in event
        assert "移出了群聊" in (await a.call("history", **group))["messages"][-1]["text"]
        await b.expect_error("history", **group)
        await b.expect_error("readFile", fid=fid, index=0)
        alert = (await b.call("list"))["alerts"][0]
        assert alert["action"] == "kickMember"
        await a.call("ackGroupAlert",gid=gid,stamp=alert["stamp"])
        assert (await b.call("list"))["alerts"]
        await b.call("ackGroupAlert",gid=gid,stamp=alert["stamp"])
        assert not (await b.call("list")).get("alerts")
        await b.call("join", gid=gid)
        await b.call("leaveGroup", gid=gid)
        assert "退出了群聊" in (await a.call("history", **group))["messages"][-1]["text"]
        await b.expect_error("send", **group, text="不应成功")
        await b.call("join", gid=gid)
        await a.call("dissolveGroup", gid=gid)
        await b.wait_push(lambda f: f.get("action") == "dissolveGroup")
        await b.expect_error("join", gid=gid)
        await a.expect_error("history", **group)
        private = await a.call("createPrivateBot", name="小蓝", avatar="default", prompt="")
        private_gid = private["group"]["gid"]
        await a.expect_error("leaveGroup", gid=private_gid)
        await a.expect_error("dissolveGroup", gid=private_gid)
        await a.expect_error("kickMember", gid=private_gid, uid=member)
        await a.call("logout", token=token)
        await a.expect_error("resume", token=token)
    print("V10 recovery, receipts and group management passed")


if __name__ == "__main__":
    asyncio.run(run())
