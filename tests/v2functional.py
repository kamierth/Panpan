"""RelayChat V2 账号聊天真实服务验收（/v2/ws）。

覆盖：注册登录、资料更新、查人、私聊收发、群聊创建/加入/广播、私聊与群聊
历史、离线历史、越权隔离、历史分页与重连、未登录拒绝。使用随机独立测试账号，

用法：
    python tests/v2functional.py [--url ws://127.0.0.1:8090/v2/ws]
"""
from __future__ import annotations

import argparse
import asyncio
import sys

from v2client import (
    AVATARS,
    DEFAULT_V2_URL,
    HISTORY_DEFAULT,
    NAME_MAX,
    PASSWORD_MAX,
    TEXT_MAX,
    V2Client,
    check,
    ensure_server_v2,
    make_password,
    unique_name,
)


async def close_all(*clients):
    for c in clients:
        if c is not None:
            await c.close()


async def expect_rejected(c: V2Client, op, **params):
    """未登录操作应被拒绝：error 帧或直接断开连接均视为拒绝。"""
    try:
        resp = await c.request(op, timeout=5.0, **params)
        check(resp.get("type") == "error", f"未登录 {op} 应被拒绝，实际 {resp}")
    except AssertionError:
        raise
    except Exception:
        pass  # 服务端直接断开连接同样视为拒绝


# ---- 测试用例 ----

async def test_register_login(url):
    c = V2Client(url)
    await c.connect()
    name = unique_name("u")
    pwd = make_password(name)
    resp = await c.request("register", name=name, password=pwd, avatar=AVATARS[0])
    check(resp.get("type") == "ok", f"register 应成功，实际 {resp}")
    check(resp.get("op") == "register" and resp.get("id"), "响应应回显 id/op")
    user = resp["data"]["user"]
    check(user.get("uid") and user["uid"].isdigit(), "uid 应为十进制字符串")
    check(user["name"] == name, "register name 回显一致")
    check(user["avatar"] == AVATARS[0], "register avatar 回显一致")
    check("password" not in user and "passhash" not in user, "user 不得含密码字段")
    uid = user["uid"]
    await c.close()

    bad = V2Client(url)
    await bad.connect()
    await bad.expect_error("login", uid=uid, password="wrong-pass-000")
    await bad.close()

    good = V2Client(url)
    await good.connect()
    u2 = (await good.call("login", uid=uid, password=pwd))["user"]
    check(u2["uid"] == uid and u2["name"] == name, "login 后身份一致")
    await good.close()


async def test_register_validation(url):
    pwd = "valid-pass-1"
    cases = [
        dict(name="", password=pwd, avatar=AVATARS[0]),
        dict(name="n" * (NAME_MAX + 1), password=pwd, avatar=AVATARS[0]),
        dict(name=unique_name("r"), password="short", avatar=AVATARS[0]),  # 7 字节
        dict(name=unique_name("r"), password="p" * (PASSWORD_MAX + 1), avatar=AVATARS[0]),
        dict(name=unique_name("r"), password=pwd, avatar="user_00"),
        dict(name=unique_name("r"), password=pwd, avatar="user_07"),
        dict(name=unique_name("r"), password=pwd, avatar="bogus"),
    ]
    for params in cases:
        c = V2Client(url)
        await c.connect()
        try:
            await c.expect_error("register", **params)
        finally:
            await c.close()


async def test_name_trim(url):
    a = V2Client(url)
    await a.connect()
    base = unique_name("t")
    user = (await a.call("register", name=f"  {base}  ",
                         password=make_password(base), avatar=AVATARS[0]))["user"]
    check(user["name"] == base, "注册名应去除首尾空白")
    b = V2Client(url)
    await b.connect()
    try:
        await b.expect_error("register", name="   ", password="valid-pass-1",
                             avatar=AVATARS[0])
    finally:
        await b.close()
    await a.close()


async def test_profile(url):
    a = V2Client(url)
    await a.connect()
    name = unique_name("p")
    pwd = make_password(name)
    user = (await a.call("register", name=name, password=pwd, avatar=AVATARS[0]))["user"]
    uid = user["uid"]
    new_name = unique_name("pn")
    upd = (await a.call("profile", name=new_name, avatar=AVATARS[1]))["user"]
    check(upd["uid"] == uid, "profile 不改 uid")
    check(upd["name"] == new_name and upd["avatar"] == AVATARS[1], "profile 更新生效")
    await a.close()

    b = V2Client(url)
    await b.connect()
    try:
        u2 = (await b.call("login", uid=uid, password=pwd))["user"]
        check(u2["name"] == new_name and u2["avatar"] == AVATARS[1], "资料持久化")
    finally:
        await b.close()


async def test_user_query(url):
    a, b = V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    try:
        na, nb = unique_name("ua"), unique_name("ub")
        ua = (await a.call("register", name=na, password=make_password(na),
                           avatar=AVATARS[0]))["user"]
        ub = (await b.call("register", name=nb, password=make_password(nb),
                           avatar=AVATARS[1]))["user"]
        got = (await a.call("user", uid=ub["uid"]))["user"]
        check(got["uid"] == ub["uid"] and got["name"] == nb and got["avatar"] == AVATARS[1],
              "查人返回对方资料")
        await a.expect_error("user", uid="1")  # 低于起始号段，必不存在
    finally:
        await close_all(a, b)


async def test_dm(url):
    a, b = V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    try:
        na, nb = unique_name("da"), unique_name("db")
        ua = (await a.call("register", name=na, password=make_password(na),
                           avatar=AVATARS[0]))["user"]
        ub = (await b.call("register", name=nb, password=make_password(nb),
                           avatar=AVATARS[1]))["user"]
        text = "hello dm 私聊"
        msg = (await a.call("send", kind="dm", target=ub["uid"], text=text))["message"]
        check(msg.get("mid") and msg["mid"].isdigit(), "mid 应为十进制字符串")
        check(msg["kind"] == "dm" and msg["target"] == ub["uid"], "send 回显 kind/target")
        check(msg["from"] == ua["uid"] and msg["text"] == text, "send 回显 from/text")
        check(isinstance(msg.get("ts"), int), "ts 为整数毫秒")

        # 双方（含发送者本人）都应收到推送。
        for cl in (a, b):
            p = await cl.wait_message(
                lambda m, t=ub["uid"], f=ua["uid"]:
                    m.get("kind") == "dm" and m.get("target") == t and m.get("from") == f,
                timeout=5.0,
            )
            check(p is not None, "dm 双方应收到推送")
            check(p["message"]["mid"] == msg["mid"], "推送与 send 回显 mid 一致")
            check(p["message"]["name"] == na and p["message"]["avatar"] == AVATARS[0],
                  "推送含发件人资料")
            check("password" not in p, "推送帧不得含密码")

        # 按 mid 去重：同一 mid 不应再次推送。
        dup = await b.wait_message(lambda m: m.get("mid") == msg["mid"], timeout=0.8)
        check(dup is None, "同一 mid 不应重复推送")

        # B 回复。
        await b.call("send", kind="dm", target=ua["uid"], text="reply")
        p = await a.wait_message(
            lambda m: m.get("kind") == "dm" and m.get("from") == ub["uid"]
                      and m.get("target") == ua["uid"],
            timeout=5.0,
        )
        check(p is not None, "a 应收到 b 的回复")

        # list.peers 应含私聊对象。
        lst = await a.call("list")
        peer_uids = {x["uid"] for x in lst.get("peers", [])}
        check(ub["uid"] in peer_uids, "list.peers 含私聊对象")
    finally:
        await close_all(a, b)


async def test_dm_validation(url):
    a = V2Client(url)
    await a.connect()
    try:
        na = unique_name("dv")
        ua = (await a.call("register", name=na, password=make_password(na),
                           avatar=AVATARS[0]))["user"]
        await a.expect_error("send", kind="dm", target=ua["uid"], text="self")
        await a.expect_error("send", kind="dm", target="99999999", text="nobody")
        await a.expect_error("send", kind="dm", target=ua["uid"], text="")
        await a.expect_error("send", kind="dm", target=ua["uid"], text="x" * (TEXT_MAX + 1))
        await a.expect_error("send", kind="bogus", target=ua["uid"], text="hi")
    finally:
        await a.close()


async def test_group(url):
    a, b, c = V2Client(url), V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    await c.connect()
    try:
        na, nb, nc = unique_name("ga"), unique_name("gb"), unique_name("gc")
        ua = (await a.call("register", name=na, password=make_password(na),
                           avatar=AVATARS[0]))["user"]
        ub = (await b.call("register", name=nb, password=make_password(nb),
                           avatar=AVATARS[1]))["user"]
        uc = (await c.call("register", name=nc, password=make_password(nc),
                           avatar=AVATARS[2]))["user"]

        gname = unique_name("grp")
        grp = (await a.call("create", name=gname))["group"]
        gid = grp["gid"]
        check(gid.isdigit(), "gid 应为十进制字符串")
        check(grp["name"] == gname and grp["owner"] == ua["uid"], "create 返回群资料")

        j1 = (await b.call("join", gid=gid))["group"]
        j2 = (await b.call("join", gid=gid))["group"]
        check(j1["gid"] == gid and j2["gid"] == gid, "join 幂等")

        text = "group hello 群聊"
        msg = (await a.call("send", kind="group", target=gid, text=text))["message"]
        for cl in (a, b):
            p = await cl.wait_message(
                lambda m: m.get("kind") == "group" and m.get("target") == gid and m.get("from") != "0",
                timeout=5.0,
            )
            check(p is not None, "群成员应收到群消息")
            check(p["message"]["text"] == text and p["message"]["from"] == ua["uid"],
                  "群消息内容/来源正确")
        check(msg["mid"].isdigit(), "群消息 mid 为十进制字符串")

        # 非成员发群消息、查群详情均被拒绝。
        await c.expect_error("send", kind="group", target=gid, text="intruder")
        await c.expect_error("group", gid=gid)

        detail = await a.call("group", gid=gid)
        member_uids = {m["uid"] for m in detail.get("members", [])}
        check(ua["uid"] in member_uids and ub["uid"] in member_uids, "group 含成员")
        check(uc["uid"] not in member_uids, "非成员不在 members")

        lst = await a.call("list")
        gids = {g["gid"] for g in lst.get("groups", [])}
        check(gid in gids, "list.groups 含本人群")
    finally:
        await close_all(a, b, c)


async def test_group_validation(url):
    a = V2Client(url)
    await a.connect()
    try:
        na = unique_name("gv")
        await a.call("register", name=na, password=make_password(na), avatar=AVATARS[0])
        await a.expect_error("create", name="")
        await a.expect_error("create", name="g" * (NAME_MAX + 1))
        await a.expect_error("join", gid="29999999")
        await a.expect_error("group", gid="29999999")
    finally:
        await a.close()


async def test_history_dm(url):
    a, b, c = V2Client(url), V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    await c.connect()
    try:
        na, nb, nc = unique_name("ha"), unique_name("hb"), unique_name("hc")
        ua = (await a.call("register", name=na, password=make_password(na),
                           avatar=AVATARS[0]))["user"]
        ub = (await b.call("register", name=nb, password=make_password(nb),
                           avatar=AVATARS[1]))["user"]
        await c.call("register", name=nc, password=make_password(nc), avatar=AVATARS[2])

        texts = [f"dm-{i}" for i in range(5)]
        for t in texts:
            await a.call("send", kind="dm", target=ub["uid"], text=t)

        hist = await a.call("history", kind="dm", target=ub["uid"])
        msgs = hist["messages"]
        check([m["text"] for m in msgs] == texts, "dm 历史按序")
        check(all(m["kind"] == "dm" and m["target"] == ub["uid"] for m in msgs),
              "历史 kind/target 正确")

        hist2 = await b.call("history", kind="dm", target=ua["uid"])
        check([m["text"] for m in hist2["messages"]] == texts, "B 侧历史一致")

        # 第三方查询的是自己的会话，不能读到 A 和 B 之间的内容。
        for peer in (ua, ub):
            hist = await c.call("history", kind="dm", target=peer["uid"])
            check(hist["messages"] == [], "第三人不应读到他人私聊")
    finally:
        await close_all(a, b, c)


async def test_history_group(url):
    a, b, c = V2Client(url), V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    await c.connect()
    try:
        na, nb, nc = unique_name("hg"), unique_name("hb2"), unique_name("hc2")
        await a.call("register", name=na, password=make_password(na), avatar=AVATARS[0])
        await b.call("register", name=nb, password=make_password(nb), avatar=AVATARS[1])
        await c.call("register", name=nc, password=make_password(nc), avatar=AVATARS[2])
        gid = (await a.call("create", name=unique_name("hgrp")))["group"]["gid"]
        await b.call("join", gid=gid)

        texts = [f"g-{i}" for i in range(3)]
        for t in texts:
            await a.call("send", kind="group", target=gid, text=t)

        hist = await a.call("history", kind="group", target=gid)
        check([m["text"] for m in hist["messages"]] == [f"「{nb}」加入了群聊"] + texts, "群历史按序")
        await c.expect_error("history", kind="group", target=gid)
    finally:
        await close_all(a, b, c)


async def test_history_pagination(url):
    a, b = V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    try:
        na, nb = unique_name("pa"), unique_name("pb")
        ua = (await a.call("register", name=na, password=make_password(na),
                           avatar=AVATARS[0]))["user"]
        ub = (await b.call("register", name=nb, password=make_password(nb),
                           avatar=AVATARS[1]))["user"]
        n = HISTORY_DEFAULT + 10  # 60
        mids = []
        for i in range(n):
            r = (await a.call("send", kind="dm", target=ub["uid"], text=f"pg-{i}"))["message"]
            mids.append(r["mid"])

        hist = await a.call("history", kind="dm", target=ub["uid"])
        msgs = hist["messages"]
        check(len(msgs) == HISTORY_DEFAULT, f"默认历史 {HISTORY_DEFAULT} 条，实际 {len(msgs)}")
        check(msgs[0]["mid"] == mids[n - HISTORY_DEFAULT], "默认历史应丢弃最旧")
        check(msgs[-1]["mid"] == mids[-1], "默认历史保留最新")

        page = await a.call("history", kind="dm", target=ub["uid"],
                            before=mids[n - HISTORY_DEFAULT])
        pmsgs = page["messages"]
        check(len(pmsgs) == n - HISTORY_DEFAULT, f"分页应返回剩余 {n - HISTORY_DEFAULT} 条")
        check([m["mid"] for m in pmsgs] == mids[: n - HISTORY_DEFAULT],
              "before 排他且正序")
    finally:
        await close_all(a, b)


async def test_offline_and_reconnect(url):
    a, b = V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    b2 = None
    try:
        na, nb = unique_name("oa"), unique_name("ob")
        ua = (await a.call("register", name=na, password=make_password(na),
                           avatar=AVATARS[0]))["user"]
        ub = (await b.call("register", name=nb, password=make_password(nb),
                           avatar=AVATARS[1]))["user"]

        await a.call("send", kind="dm", target=ub["uid"], text="online-0")
        await b.close()  # b 离线

        offline = [f"offline-{i}" for i in range(3)]
        for t in offline:
            await a.call("send", kind="dm", target=ub["uid"], text=t)

        b2 = V2Client(url)
        await b2.connect()
        u2 = (await b2.call("login", uid=ub["uid"], password=make_password(nb)))["user"]
        check(u2["uid"] == ub["uid"] and u2["name"] == nb, "重连后身份一致")

        hist = await b2.call("history", kind="dm", target=ua["uid"])
        texts = [m["text"] for m in hist["messages"]]
        check(texts == ["online-0"] + offline, "离线消息已持久化且按序完整")

        await b2.call("send", kind="dm", target=ua["uid"], text="back")
        p = await a.wait_message(
            lambda m: m.get("kind") == "dm" and m.get("from") == ub["uid"],
            timeout=5.0,
        )
        check(p is not None, "重连后可正常收发")
    finally:
        await close_all(a, b, b2)


async def test_require_auth(url):
    c = V2Client(url)
    await c.connect()
    try:
        await expect_rejected(c, "list")
        await expect_rejected(c, "send", kind="dm", target="100001", text="hi")
        await expect_rejected(c, "profile", name="x", avatar=AVATARS[0])
    finally:
        await c.close()


TESTS = [
    ("注册与登录", test_register_login),
    ("注册参数校验", test_register_validation),
    ("名称去空白", test_name_trim),
    ("资料更新持久化", test_profile),
    ("查人", test_user_query),
    ("私聊收发与去重", test_dm),
    ("私聊参数校验", test_dm_validation),
    ("群聊创建/加入/广播/隔离", test_group),
    ("群参数校验", test_group_validation),
    ("私聊历史", test_history_dm),
    ("群聊历史", test_history_group),
    ("历史分页", test_history_pagination),
    ("离线历史与重连", test_offline_and_reconnect),
    ("未登录拒绝", test_require_auth),
]


async def run_v2functional(url=DEFAULT_V2_URL):
    await ensure_server_v2(url)
    results = []
    for name, fn in TESTS:
        try:
            detail = await fn(url)
            results.append({"name": name, "ok": True, "detail": detail or "OK"})
        except Exception as exc:  # noqa: BLE001
            results.append({"name": name, "ok": False,
                            "detail": f"{type(exc).__name__}: {exc}"})
    return results


def main(argv=None):
    ap = argparse.ArgumentParser(description="RelayChat V2 账号聊天验收")
    ap.add_argument("--url", default=DEFAULT_V2_URL, help="V2 WebSocket 地址")
    args = ap.parse_args(argv)
    results = asyncio.run(run_v2functional(args.url))
    failed = 0
    for r in results:
        status = "PASS" if r["ok"] else "FAIL"
        print(f"[{status}] {r['name']}: {r['detail']}")
        if not r["ok"]:
            failed += 1
    print(f"V2 验收: {len(results) - failed} 通过, {failed} 失败")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
