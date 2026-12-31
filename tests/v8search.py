"""Search and recall acceptance. Only run against the isolated test server."""
import asyncio
import datetime
import secrets
from v2client import V2Client
from v3client import upload_file

URL = "ws://127.0.0.1:8091/v2/ws"


async def run():
    async with V2Client(URL) as a, V2Client(URL) as b, V2Client(URL) as outsider:
        async def register(client, name):
            result = await client.call("register", name=name, password=secrets.token_hex(14), avatar="default")
            return result["user"]["uid"]
        me = await register(a, "小青")
        peer = await register(b, "小蓝")
        await register(outsider, "小白")
        gid = (await a.call("create", name="记录验收"))["group"]["gid"]
        await b.call("join", gid=gid)
        group = dict(kind="group", target=gid)
        dm = dict(kind="dm", target=peer)
        token = secrets.token_hex(5)
        direct = (await a.call("send", **dm, text=token))["message"]
        mid = direct["mid"]
        first = (await b.call("send", **group, text=token+" https://example.org"))["message"]
        await a.call("send", **group, text="引用", replyTo=first["mid"])
        hits = (await a.call("searchMessages", query=token))["messages"]
        assert [h["sessionTarget"] for h in hits] == [gid, peer]
        assert not (await outsider.call("searchMessages", query=token))["messages"]
        await outsider.expect_error("searchMessages", **group, query=token)
        await outsider.expect_error("history", **group, around=first["mid"])
        date = datetime.datetime.fromtimestamp(int(first["ts"])/1000).date().isoformat()
        result = await a.call("searchMessages", **group, date=date, sender="小蓝", category="link", query=token)
        assert [h["mid"] for h in result["messages"]] == [first["mid"]]
        assert not (await a.call("searchMessages", **group, sender="小青", query=token))["messages"]
        await b.call("hideSession",kind="group",target=gid)
        assert [h["sessionTarget"] for h in (await b.call("searchMessages",query=token))["messages"]] == [me]
        await b.call("restoreSession",kind="group",target=gid)
        print("PASS global and scoped search, hidden sessions, date, sender, link and access control")
        await b.expect_error("recall", mid=mid)
        await a.call("recall", mid=mid)
        assert await b.wait_push(lambda e:e.get("type")=="recalled" and e["mid"]==mid)
        await a.expect_error("recall", mid=mid)
        assert (await b.call("history", kind="dm", target=me))["messages"][-1]["recalled"]
        await outsider.expect_error("recall", mid=first["mid"])
        await a.call("recall", mid=first["mid"])
        h = (await b.call("history", **group))["messages"]
        assert h[-2]["recalled"] and "群主" in h[-2]["text"] and not h[-1].get("quote")
        assert not (await a.call("searchMessages", query=token))["messages"]
        await a.expect_error("send", **group, text="bad", replyTo=first["mid"])
        fid, result = await upload_file(b, **group, name="example.txt", raw=b"test", image=False)
        assert (await a.call("searchMessages", **group, category="file"))["messages"]
        await b.call("recall", mid=result["message"]["mid"])
        await a.expect_error("readFile", fid=fid, index=0)
        from pathlib import Path
        icon = Path(__file__).resolve().parents[1]/"client/qml/assets/brand/icon.png"
        image, res = await upload_file(a, **group, name="sample.png",raw=icon.read_bytes(), image=True)
        found = await b.call("searchMessages", **group, category="image",query="sample.png")
        assert found["messages"][0]["mid"] == res["message"]["mid"]
        await a.call("recall",mid=res["message"]["mid"])
        await b.expect_error("readFile",fid=image,index=0)
        print("PASS private, owner, image and file recall, quote invalidation and push")
        for i in range(60):
            await a.call("send", **group, text="分页 "+str(i))
        page = await a.call("searchMessages", query="分页", **group)
        assert page["more"] and len(page["messages"]) == 30
        page2 = await a.call("searchMessages", query="分页", before=page["messages"][-1]["mid"], **group)
        assert len(page2["messages"]) == 30
        hit = page2["messages"][-1]["mid"]
        assert any(m["mid"] == hit for m in (await a.call("history", **group, around=hit))["messages"])
        print("PASS pagination and jump beyond recent history")


if __name__ == "__main__":
    asyncio.run(run())
