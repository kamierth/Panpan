"""RelayChat V3 增量协议验收（/v2/ws）。

覆盖：文件发送（beginFile/partFile/finishFile）、下载还原（readFile）、历史补 file、
私聊与群聊越权隔离、大小与参数校验、未登录拒绝；机器人列表、群主增删、成员查看、
权限隔离与参数校验。

askBot 成功路径会触发服务端付费 AI（ai::submit），按约定本套测试不调用付费 API，
仅覆盖其在 AI 调用之前即可判定的失败场景（非成员、非法 bid、空文本、不存在群等）。

用法：
    python tests/v3functional.py [--url ws://127.0.0.1:8090/v2/ws]
"""
from __future__ import annotations

import argparse
import asyncio
import sys

from v2client import (
    AVATARS,
    V2Client,
    check,
    ensure_server_v2,
    make_password,
    unique_name,
)
from v3client import (
    BOT_AVATAR_DEFAULT,
    BOT_AVATAR_JPEG_PREFIX,
    CHUNK_RAW,
    DEFAULT_V3_URL,
    FILE_SIZE_MAX,
    PROMPT_MAX,
    download_file,
    upload_file,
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


def sample_bytes(n: int) -> bytes:
    """返回确定性且非全零的 n 字节样本。"""
    return bytes(i % 256 for i in range(n))


async def register(c: V2Client, prefix: str, avatar: str):
    """注册一个随机独立账号并返回 user。"""
    name = unique_name(prefix)
    return (await c.call("register", name=name, password=make_password(name),
                         avatar=avatar))["user"]


async def make_dm_pair(a: V2Client, b: V2Client):
    """注册互不相同的两个用户，返回 (ua, ub)。"""
    ua = await register(a, "fa", AVATARS[0])
    ub = await register(b, "fb", AVATARS[1])
    return ua, ub


async def make_group(owner: V2Client, member: V2Client):
    """owner 建群、member 加入，返回 (gid, u_owner, u_member)。"""
    uo = await register(owner, "oa", AVATARS[0])
    um = await register(member, "mb", AVATARS[1])
    gid = (await owner.call("create", name=unique_name("v3g")))["group"]["gid"]
    await member.call("join", gid=gid)
    return gid, uo, um


# ---- 文件测试 ----

async def test_file_dm_roundtrip(url):
    a, b = V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    try:
        ua, ub = await make_dm_pair(a, b)
        name = "notes.txt"
        raw = sample_bytes(CHUNK_RAW * 2 + 1000)  # 两个整块 + 短末块
        size = len(raw)

        fid, finish = await upload_file(a, kind="dm", target=ub["uid"], name=name,
                                        raw=raw, image=False)
        msg = finish["message"]
        check(msg["kind"] == "dm" and msg["target"] == ub["uid"], "文件消息回显 kind/target")
        check(msg["from"] == ua["uid"], "文件消息 from 为发送者")
        check(msg["text"] == f"[文件] {name}", "非图片文件 text 为 [文件] 文件名")
        f = msg.get("file")
        check(f is not None, "文件消息应含 file 字段")
        check(f["fid"] == fid and f["name"] == name and f["size"] == size
              and f["image"] is False, "file 字段完整且一致")

        # 双方（含发送者本人）都应收到文件消息推送。
        for cl in (a, b):
            p = await cl.wait_message(
                lambda m: m.get("kind") == "dm" and m.get("target") == ub["uid"]
                          and m.get("file"),
                timeout=5.0,
            )
            check(p is not None, "文件消息应推送给双方")
            check(p["message"]["mid"] == msg["mid"], "推送与 finishFile 回显 mid 一致")
            check(p["message"]["file"]["fid"] == fid, "推送含 file.fid")

        # 收件人逐块下载并还原。
        got = await download_file(b, fid, size)
        check(got == raw, "下载字节与上传原始字节完全一致")

        # 历史应含该文件消息并补 file 字段。
        hist = await b.call("history", kind="dm", target=ua["uid"])
        fmsgs = [m for m in hist["messages"] if m.get("file")]
        check(len(fmsgs) == 1 and fmsgs[0]["file"]["fid"] == fid, "历史已补 file 字段")
    finally:
        await close_all(a, b)


async def test_file_image(url):
    a, b = V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    try:
        ua, ub = await make_dm_pair(a, b)
        raw = b"\xff\xd8\xff" + sample_bytes(100)  # 仅测协议字段，不校验真实图片
        fid, finish = await upload_file(a, kind="dm", target=ub["uid"], name="pic.jpg",
                                        raw=raw, image=True)
        msg = finish["message"]
        check(msg["text"] == "[图片]", "图片消息 text 为 [图片]")
        check(msg["file"]["image"] is True and msg["file"]["fid"] == fid, "file.image=True")
    finally:
        await close_all(a, b)


async def test_file_group(url):
    a, b, c = V2Client(url), V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    await c.connect()
    try:
        gid, ua, ub = await make_group(a, b)
        await register(c, "fc", AVATARS[2])  # c 不入群

        # 非成员不能向群上传文件。
        await c.expect_error("beginFile", kind="group", target=gid, name="x.bin",
                             size=1, image=False)

        raw = sample_bytes(CHUNK_RAW + 7)
        fid, finish = await upload_file(a, kind="group", target=gid, name="g.png",
                                        raw=raw, image=True)
        await c.expect_error("readFile", fid=fid, index=0, binary=True)
        blocks = await asyncio.gather(*(b.call("readFile", fid=fid, index=i, binary=True)
                                        for i in range(2)))
        check(b"".join(block["block"] for block in blocks) == raw, "二进制分块拼接和尾块校验")
        msg = finish["message"]
        check(msg["kind"] == "group" and msg["target"] == gid, "群文件消息 kind/target 正确")
        check(msg["from"] == ua["uid"], "群文件 from 为上传者")

        # 群成员可下载并还原。
        got = await download_file(b, fid, len(raw))
        check(got == raw, "群成员下载字节一致")

        # 非成员不可下载、不可见历史。
        await c.expect_error("readFile", fid=fid, index=0)
        public = await c.call("findGroup", gid=gid)
        check(set(public) == {"gid", "name"} and public["gid"] == gid, "群搜索只返回号码与群名")
        await c.expect_error("history", kind="group", target=gid)
    finally:
        await close_all(a, b, c)


async def test_file_dm_isolation(url):
    a, b, c = V2Client(url), V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    await c.connect()
    try:
        ua, ub = await make_dm_pair(a, b)
        uc = await register(c, "fc", AVATARS[2])

        raw = sample_bytes(5)
        fid, _ = await upload_file(a, kind="dm", target=ub["uid"], name="secret.bin",
                                   raw=raw, image=False)

        # 第三方既不能下载文件，也不能查看该私聊历史。
        await c.expect_error("readFile", fid=fid, index=0)
        # DM 的 target 是对方，查询的是 C-A 和 C-B，两者都应为空。
        for peer in (ua, ub):
            result = await c.call("history", kind="dm", target=peer["uid"])
            check(result["messages"] == [], "第三人的会话中不得出现 A-B 的消息")
    finally:
        await close_all(a, b, c)


async def test_file_validation(url):
    a, b = V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    try:
        ua, ub = await make_dm_pair(a, b)

        # beginFile 会话/文件名/大小校验。
        await a.expect_error("beginFile", kind="dm", target=ua["uid"], name="x.bin",
                             size=1, image=False)  # 发给自己
        await a.expect_error("beginFile", kind="dm", target="99999999", name="x.bin",
                             size=1, image=False)  # 不存在用户
        await a.expect_error("beginFile", kind="dm", target=ub["uid"], name="x.bin",
                             size=0, image=False)  # 小于 1 字节
        await a.expect_error("beginFile", kind="dm", target=ub["uid"], name="x.bin",
                             size=FILE_SIZE_MAX + 1, image=False)  # 超过 8 MiB
        await a.expect_error("beginFile", kind="dm", target=ub["uid"], name="",
                             size=1, image=False)  # 空文件名
        await a.expect_error("beginFile", kind="bogus", target=ub["uid"], name="x.bin",
                             size=1, image=False)  # 非法 kind
        await a.expect_error("beginFile", kind="group", target="29999999", name="x.bin",
                             size=1, image=False)  # 不存在群

        # partFile / finishFile / readFile 的未知 fid。
        await a.expect_error("partFile", fid="999999", index=0, chunk="AA==")
        await a.expect_error("finishFile", fid="999999")
        await a.expect_error("readFile", fid="999999", index=0)

        # 未 finish 的文件不可下载。
        fid = (await a.call("beginFile", kind="dm", target=ub["uid"], name="x.bin",
                            size=3, image=False))["fid"]
        await a.expect_error("readFile", fid=fid, index=0)
    finally:
        await close_all(a, b)


# ---- 机器人测试 ----

async def test_bots_add_remove(url):
    owner, member = V2Client(url), V2Client(url)
    await owner.connect()
    await member.connect()
    try:
        gid, uo, um = await make_group(owner, member)

        data = await owner.call("bots", gid=gid)
        check(data.get("bots") == [], "初始机器人列表为空")

        # 群主增机器人（default 头像）。
        data = await owner.call("addBot", gid=gid, name="小助手",
                                avatar=BOT_AVATAR_DEFAULT, prompt="你是贴心助手")
        bots = data["bots"]
        check(len(bots) == 1, "addBot 后列表含 1 个机器人")
        b0 = bots[0]
        check(b0["name"] == "小助手" and b0["avatar"] == BOT_AVATAR_DEFAULT, "机器人字段回显")
        check(isinstance(b0["bid"], str) and b0["bid"], "bid 应为非空字符串")
        check("prompt" not in b0, "机器人列表不得暴露 prompt")
        bid = b0["bid"]

        # data URL 头像同样被接受。
        avatar = BOT_AVATAR_JPEG_PREFIX + "QUJD"  # base64 的 "ABC"
        data = await owner.call("addBot", gid=gid, name="图灵", avatar=avatar,
                                prompt="你懂图片")
        check(len(data["bots"]) == 2, "可同时存在多个机器人")
        check(data["bots"][1]["avatar"] == avatar, "data URL 头像回显一致")

        # 成员可查看列表，但无权增删。
        data = await member.call("bots", gid=gid)
        check(len(data["bots"]) == 2 and data["bots"][0]["bid"] == bid, "成员可查看列表")
        await member.expect_error("addBot", gid=gid, name="x",
                                  avatar=BOT_AVATAR_DEFAULT, prompt="p")
        await member.expect_error("removeBot", gid=gid, bid=bid)

        # 群主删除后列表为空。
        data = await owner.call("removeBot", gid=gid, bid=bid)
        check(len(data["bots"]) == 1, "removeBot 后仅剩 1 个")
        data = await owner.call("removeBot", gid=gid, bid=data["bots"][0]["bid"])
        check(data["bots"] == [], "全部删除后列表为空")
    finally:
        await close_all(owner, member)


async def test_bots_permissions(url):
    owner, member, outsider = V2Client(url), V2Client(url), V2Client(url)
    await owner.connect()
    await member.connect()
    await outsider.connect()
    try:
        gid, uo, um = await make_group(owner, member)
        await register(outsider, "oc", AVATARS[2])  # 不入群

        bid = (await owner.call("addBot", gid=gid, name="值班",
                                avatar=BOT_AVATAR_DEFAULT, prompt="你是值班机器人"))["bots"][0]["bid"]

        # 非成员一切机器人操作均被拒绝。
        await outsider.expect_error("bots", gid=gid)
        await outsider.expect_error("addBot", gid=gid, name="x",
                                    avatar=BOT_AVATAR_DEFAULT, prompt="p")
        await outsider.expect_error("removeBot", gid=gid, bid=bid)
        await outsider.expect_error("askBot", gid=gid, bid=bid, text="hi")

        # 成员可查看、可进行（AI 前）失败的 askBot，但不能增删。
        data = await member.call("bots", gid=gid)
        check(len(data["bots"]) == 1, "成员查看列表正常")
        await member.expect_error("addBot", gid=gid, name="x",
                                  avatar=BOT_AVATAR_DEFAULT, prompt="p")
        await member.expect_error("removeBot", gid=gid, bid=bid)
    finally:
        await close_all(owner, member, outsider)


async def test_bots_validation(url):
    owner, member = V2Client(url), V2Client(url)
    await owner.connect()
    await member.connect()
    try:
        gid, uo, um = await make_group(owner, member)

        # avatar 非法：非 default 且非 jpeg data URL；或超长。
        await owner.expect_error("addBot", gid=gid, name="b1", avatar="bogus", prompt="p")
        await owner.expect_error("addBot", gid=gid, name="b2",
                                 avatar="data:image/png;base64,AAAA", prompt="p")
        too_long = BOT_AVATAR_JPEG_PREFIX + "A" * 16000  # 远超 16000 字符
        await owner.expect_error("addBot", gid=gid, name="b3", avatar=too_long, prompt="p")

        # prompt 可留空，仍限制为 1500 字符。
        empty = await owner.call("addBot", gid=gid, name="b4",
                                 avatar=BOT_AVATAR_DEFAULT, prompt="")
        assert empty["bots"][0]["model"]
        await owner.call("removeBot",gid=gid,bid=empty["bots"][0]["bid"])
        await owner.expect_error("addBot", gid=gid, name="b5",
                                 avatar=BOT_AVATAR_DEFAULT, prompt="p" * (PROMPT_MAX + 1))

        # askBot 在 AI 调用之前即可判定的失败场景（不触发付费 API）。
        bid = (await owner.call("addBot", gid=gid, name="ok",
                                avatar=BOT_AVATAR_DEFAULT, prompt="p"))["bots"][0]["bid"]
        await member.expect_error("askBot", gid=gid, bid=bid, text="")
        await member.expect_error("askBot", gid=gid, bid="999999", text="hi")
        await member.expect_error("askBot", gid="29999999", bid=bid, text="hi")
    finally:
        await close_all(owner, member)


async def test_require_auth_v3(url):
    c = V2Client(url)
    await c.connect()
    try:
        cases = [
            ("beginFile", dict(kind="dm", target="100001", name="x", size=1, image=False)),
            ("partFile", dict(fid="1", index=0, chunk="AA==")),
            ("finishFile", dict(fid="1")),
            ("readFile", dict(fid="1", index=0)),
            ("bots", dict(gid="200001")),
            ("addBot", dict(gid="200001", name="x", avatar="default", prompt="p")),
            ("removeBot", dict(gid="200001", bid="1")),
            ("askBot", dict(gid="200001", bid="1", text="hi")),
        ]
        for op, params in cases:
            await expect_rejected(c, op, **params)
    finally:
        await c.close()


TESTS = [
    ("文件私聊收发与下载还原", test_file_dm_roundtrip),
    ("图片文件消息标记", test_file_image),
    ("群文件与成员下载隔离", test_file_group),
    ("私聊文件越权隔离", test_file_dm_isolation),
    ("文件参数校验", test_file_validation),
    ("机器人列表与群主增删", test_bots_add_remove),
    ("机器人权限隔离", test_bots_permissions),
    ("机器人参数校验", test_bots_validation),
    ("V3 未登录拒绝", test_require_auth_v3),
]


async def run_v3functional(url=DEFAULT_V3_URL):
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
    ap = argparse.ArgumentParser(description="RelayChat V3 增量协议验收")
    ap.add_argument("--url", default=DEFAULT_V3_URL, help="V2/V3 WebSocket 地址")
    args = ap.parse_args(argv)
    results = asyncio.run(run_v3functional(args.url))
    failed = 0
    for r in results:
        status = "PASS" if r["ok"] else "FAIL"
        print(f"[{status}] {r['name']}: {r['detail']}")
        if not r["ok"]:
            failed += 1
    print(f"V3 验收: {len(results) - failed} 通过, {failed} 失败")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
