"""RelayChat V5 记忆与滚动上下文压缩协议验收（/v2/ws）。

覆盖：botMemory / clearBotMemory（保留 messages）/ 权限隔离 / compactBot 校验。
本套测试不调用付费 AI：仅覆盖无需 AI 即可判定的成功与失败路径。

测试自身负责在 WSL 中启动测试服务（端口 8091、临时 SQLite DB + 临时密钥库），
结束后终止服务进程并清理临时文件。
"""
from __future__ import annotations

import asyncio
import os
import subprocess
import sys
import time

from v2client import (
    V2Client,
    check,
    close_ws,
    make_password,
    open_websocket,
    unique_name,
)

URL = os.getenv("RELAY_TEST_URL", "ws://127.0.0.1:8091/v2/ws")
BIN = os.getenv("RELAY_BIN", "~/relaychat-build/relaychat")


def wsl(args: str) -> str:
    return subprocess.run(
        ["wsl.exe", "-e", "bash", "-lc", args],
        capture_output=True, text=True,
    ).stdout.strip()


async def wait_ready(url: str, timeout: float = 25.0) -> None:
    deadline = time.monotonic() + timeout
    while True:
        try:
            ws = await open_websocket(url, open_timeout=2.0)
            await close_ws(ws)
            return
        except Exception:
            if time.monotonic() > deadline:
                raise
            await asyncio.sleep(0.3)


async def register(client: V2Client, prefix: str):
    name = unique_name(prefix)
    return (await client.call("register", name=name,
                              password=make_password(name), avatar="default"))["user"]


async def make_group(owner: V2Client, member: V2Client):
    uo = await register(owner, "mo")
    um = await register(member, "mm")
    gid = (await owner.call("create", name=unique_name("v5g")))["group"]["gid"]
    await member.call("join", gid=gid)
    return gid, uo, um


async def add_bot(owner: V2Client, gid: str, name: str = "记") -> str:
    bots = (await owner.call("addBot", gid=gid, name=name, prompt="你是记忆助手",
                             avatar="default"))["bots"]
    return bots[0]["bid"]


async def close_all(*clients: V2Client) -> None:
    for c in clients:
        await c.close()


async def test_memory_basics(url):
    a, b, c = V2Client(url), V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    await c.connect()
    try:
        gid, _ua, _ub = await make_group(a, b)
        await register(c, "out")
        bid = await add_bot(a, gid)
        m = (await a.call("botMemory", gid=gid, bid=bid))["memory"]
        check(m["gid"] == gid and m["bid"] == bid, "memory 回显 gid/bid")
        check(m["hasSummary"] is False and m["summary"] == "", "初始无摘要")
        check(m["activeMessages"] == 0 and m["estimatedTokens"] == 0, "初始无活跃消息")
        check(m["compacting"] is False, "初始未压缩")
        check(m["summarizedUntilMid"] == "0" and m["clearAfterMid"] == "0", "初始水位为 0")
        check(m["updatedAt"] == 0, "初始 updatedAt 为 0")
        check((await b.call("botMemory", gid=gid, bid=bid))["memory"]["activeMessages"] == 0,
              "群成员可查看记忆")
        await c.expect_error("botMemory", gid=gid, bid=bid)
        await a.expect_error("botMemory", gid=gid, bid="999999")
        print("PASS memory basics")
    finally:
        await close_all(a, b, c)


async def test_clear_memory(url):
    a, b = V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    try:
        gid, _ua, _ub = await make_group(a, b)
        bid = await add_bot(a, gid)
        initial = (await a.call("history", kind="group", target=gid))["messages"]
        assert len(initial)==1 and initial[0]["from"]=="0"
        m = (await a.call("clearBotMemory", gid=gid, bid=bid))["memory"]
        check(m["clearAfterMid"] == initial[0]["mid"] and m["activeMessages"] == 0, "系统消息占用编号但不计入 AI 上下文")
        for t in ("一", "二", "三"):
            await a.call("send", kind="group", target=gid, text=t)
        m = (await a.call("botMemory", gid=gid, bid=bid))["memory"]
        check(m["activeMessages"] == 3 and m["estimatedTokens"] > 0, "活跃消息统计")
        await b.expect_error("clearBotMemory", gid=gid, bid=bid)
        m = (await a.call("clearBotMemory", gid=gid, bid=bid))["memory"]
        check(m["activeMessages"] == 0 and m["clearAfterMid"] != "0", "清空后活跃为 0")
        check(m["hasSummary"] is False, "清空后无摘要")
        push = await b.wait_push(lambda f: f.get("type") == "botMemoryChanged"
                                 and f.get("gid") == gid and f.get("bid") == bid, timeout=5.0)
        check(push is not None, "清空记忆广播 botMemoryChanged")
        hist = (await a.call("history", kind="group", target=gid))["messages"]
        check(len(hist) == 4 and hist[0]["mid"] == initial[0]["mid"], "清空记忆不删除消息")
        await a.call("send", kind="group", target=gid, text="四")
        check((await a.call("botMemory", gid=gid, bid=bid))["memory"]["activeMessages"] == 1,
              "清空后新消息重新计数")
        print("PASS clear memory preserves messages")
    finally:
        await close_all(a, b)


async def test_compact_validation(url):
    a, b = V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    try:
        gid, _ua, _ub = await make_group(a, b)
        bid = await add_bot(a, gid)
        err = await a.expect_error("compactBot", gid=gid, bid=bid)
        check("压缩" in err and "暂无" in err, f"消息过少拒绝压缩: {err}")
        await b.expect_error("compactBot", gid=gid, bid=bid)
        await a.expect_error("compactBot", gid="29999999", bid=bid)
        await a.expect_error("compactBot", gid=gid, bid="999999")
        print("PASS compactBot validation")
    finally:
        await close_all(a, b)


async def test_private_ai(url):
    a, b = V2Client(url), V2Client(url)
    await a.connect()
    await b.connect()
    try:
        await register(a, "pa")
        await register(b, "pb")
        priv = await a.call("createPrivateBot", name="私密", prompt="p", avatar="default")
        gid = priv["group"]["gid"]
        bid = priv["bots"][0]["bid"]
        check((await a.call("botMemory", gid=gid, bid=bid))["memory"]["activeMessages"] == 0,
              "私聊 AI 主人可查看")
        await b.expect_error("botMemory", gid=gid, bid=bid)
        await b.expect_error("clearBotMemory", gid=gid, bid=bid)
        await a.call("clearBotMemory", gid=gid, bid=bid)
        print("PASS private AI memory access")
    finally:
        await close_all(a, b)


async def run_all(url):
    await wait_ready(url)
    for fn in (test_memory_basics, test_clear_memory,
               test_compact_validation, test_private_ai):
        await fn(url)
        print(f"  ok {fn.__name__}")


def main():
    tmpdir = wsl("mktemp -d")
    if not tmpdir:
        print("无法创建 WSL 临时目录")
        return 1
    db = f"{tmpdir}/chat.sqlite3"
    keys = f"{tmpdir}/keys.sqlite3"
    server = subprocess.Popen(
        ["wsl.exe", "-e", "bash", "-lc",
         f"RELAY_DB={db} RELAY_KEYS={keys} {BIN} --test-server "
         f"& echo $! > {tmpdir}/pid; wait"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    failed = 0
    try:
        asyncio.run(run_all(URL))
    except Exception as exc:  # noqa: BLE001
        failed = 1
        print(f"FAIL: {type(exc).__name__}: {exc}")
    finally:
        pid = wsl(f"cat {tmpdir}/pid 2>/dev/null")
        if pid:
            wsl(f"kill {pid} 2>/dev/null || true")
        try:
            server.wait(timeout=10)
        except subprocess.TimeoutExpired:
            server.kill()
        wsl(f"rm -rf {tmpdir}")
    print("v5 记忆验收: 通过" if not failed else "v5 记忆验收: 失败")
    return failed


if __name__ == "__main__":
    sys.exit(main())
