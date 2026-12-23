"""RelayChat V6 群资料与系统通知协议验收（/v2/ws）。

覆盖：群名称/群头像修改与校验、系统通知推送与历史、AI 改名/换头像通知、
私聊 AI 不产生系统通知、系统通知不计入未读与 AI 记忆上下文。
本套测试不调用付费 AI。

测试自身负责在 WSL 中启动测试服务（端口 8091、临时 SQLite DB + 临时密钥库），
结束后终止服务进程并清理临时文件。
"""
from __future__ import annotations

import asyncio
import json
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

SAMPLE_AVATAR = "data:image/jpeg;base64,/9j/4AAQSkZJRg=="
SYSTEM_FROM = "0"
SYSTEM_NAME = "system"


class MetaClient(V2Client):
    """保留 groupChanged 推送的客户端（v2client 默认过滤该类型）。"""

    async def _read_loop(self):
        try:
            async for raw in self.ws:
                try:
                    frame = json.loads(raw)
                except (json.JSONDecodeError, TypeError):
                    frame = {"type": "_bad_json"}
                if frame.get("type") in ("ok", "error"):
                    fut = self._pending.pop(frame.get("id"), None)
                    if fut is not None and not fut.done():
                        fut.set_result(frame)
                else:
                    await self._pushes.put(frame)
        except Exception:
            pass
        finally:
            for fut in self._pending.values():
                if not fut.done():
                    fut.set_exception(ConnectionError("connection closed"))
            self._pending.clear()
            await self._pushes.put(None)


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


async def close_all(*clients: V2Client) -> None:
    for c in clients:
        await c.close()


def drain_pushes(client: V2Client) -> None:
    """丢弃队列中此前操作遗留的推送，避免影响后续断言。"""
    while True:
        try:
            client._pushes.get_nowait()
        except asyncio.QueueEmpty:
            return


def is_system_message(msg: dict | None, gid: str, *needles: str) -> bool:
    if not isinstance(msg, dict):
        return False
    if msg.get("from") != SYSTEM_FROM or msg.get("name") != SYSTEM_NAME:
        return False
    if msg.get("target") != gid:
        return False
    text = msg.get("text", "")
    return all(n in text for n in needles)


async def wait_system_notice(client: V2Client, gid: str, *needles: str,
                             timeout: float = 5.0) -> dict:
    frame = await client.wait_message(
        lambda m: is_system_message(m, gid, *needles), timeout=timeout)
    check(frame is not None, f"未收到系统通知: {needles}")
    return frame["message"]


async def wait_group_change_and_notice(client: V2Client, gid: str, *needles: str,
                                       timeout: float = 5.0) -> dict:
    """等待同一操作触发的 groupChanged 与系统通知，两者到达顺序不限。"""
    pending = {
        "groupChanged": lambda f: f.get("type") == "groupChanged" and f.get("gid") == gid,
        "notice": lambda f: (f.get("type") == "message"
                             and is_system_message(f.get("message"), gid, *needles)),
    }
    found = {}
    deadline = time.monotonic() + timeout
    while pending:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise AssertionError(f"缺少推送 {list(pending)}，已收到 {list(found)}")
        frame = await client.wait_push(
            lambda f: any(p(f) for p in pending.values()), timeout=remaining)
        if frame is None:
            raise AssertionError(f"缺少推送 {list(pending)}，已收到 {list(found)}")
        for key, pred in list(pending.items()):
            if pred(frame):
                found[key] = frame
                del pending[key]
                break
    return found


def check_no_notice_field(obj, path: str = "data") -> None:
    """响应中不得暴露内部 _notice 字段（含嵌套结构）。"""
    if isinstance(obj, dict):
        check("_notice" not in obj, f"{path} 不应包含 _notice")
        for k, v in obj.items():
            check_no_notice_field(v, f"{path}.{k}")
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            check_no_notice_field(v, f"{path}[{i}]")


async def group_in_list(client: V2Client, gid: str) -> dict:
    lst = await client.call("list")
    for g in lst.get("groups", []):
        if g.get("gid") == gid:
            return g
    raise AssertionError(f"list 未包含群 {gid}")


async def test_rename_and_avatar_group(url):
    a, b = MetaClient(url), MetaClient(url)
    await a.connect()
    await b.connect()
    try:
        await register(a, "ga")
        await register(b, "gb")
        created = await a.call("create", name=unique_name("v6g"))
        group = created["group"]
        gid = group["gid"]
        check(group.get("avatar") == "default", "create 返回默认群头像")
        await b.call("join", gid=gid)
        check((await a.call("group", gid=gid))["group"].get("avatar") == "default",
              "group 返回默认群头像")
        check((await group_in_list(a, gid)).get("avatar") == "default",
              "a list 返回默认群头像")
        check((await group_in_list(b, gid)).get("avatar") == "default",
              "b list 返回默认群头像")

        await b.expect_error("renameGroup", gid=gid, name=unique_name("bad"))
        await b.expect_error("groupAvatar", gid=gid, avatar=SAMPLE_AVATAR)
        for bad in ("", "   ", "长" * 25, "a\nb"):
            await a.expect_error("renameGroup", gid=gid, name=bad)
        for bad_avatar in (
            "https://evil.example/a.jpg",
            "data:image/png;base64,abc",
            "data:image/jpeg;base64," + "A" * 16001,
        ):
            await a.expect_error("groupAvatar", gid=gid, avatar=bad_avatar)

        priv = await a.call("createPrivateBot", name=unique_name("v6p"),
                            prompt="你是私聊助手", avatar="default")
        pgid = priv["group"]["gid"]
        await a.expect_error("renameGroup", gid=pgid, name=unique_name("pre"))
        await a.expect_error("groupAvatar", gid=pgid, avatar=SAMPLE_AVATAR)

        drain_pushes(a)
        drain_pushes(b)
        renamed = await a.call("renameGroup", gid=gid, name="新群名")
        check(renamed["group"].get("name") == "新群名", "renameGroup 返回新群名")
        pushes = await wait_group_change_and_notice(b, gid, "新群名")
        check(pushes["groupChanged"].get("gid") == gid, "groupChanged 指向目标群")
        await wait_system_notice(a, gid, "新群名")

        drain_pushes(a)
        drain_pushes(b)
        again = await a.call("renameGroup", gid=gid, name="新群名")
        check(again["group"].get("name") == "新群名", "同名重命名返回当前群名")
        duplicate = await b.wait_message(
            lambda m: is_system_message(m, gid, "新群名"), timeout=0.5)
        check(duplicate is None, "同名重命名不重复推送系统通知")

        check((await a.call("group", gid=gid))["group"].get("name") == "新群名",
              "group 群名已更新")
        check((await b.call("group", gid=gid))["group"].get("name") == "新群名",
              "成员 group 群名已更新")
        check((await group_in_list(a, gid)).get("name") == "新群名", "a list 群名已更新")
        check((await group_in_list(b, gid)).get("name") == "新群名", "b list 群名已更新")

        drain_pushes(a)
        drain_pushes(b)
        changed = await a.call("groupAvatar", gid=gid, avatar=SAMPLE_AVATAR)
        check(changed["group"].get("avatar") == SAMPLE_AVATAR,
              "groupAvatar 返回新群头像")
        await wait_group_change_and_notice(b, gid, "更换了群头像")
        await wait_system_notice(a, gid, "更换了群头像")
        check((await a.call("group", gid=gid))["group"].get("avatar") == SAMPLE_AVATAR,
              "group 群头像已更新")
        check((await group_in_list(a, gid)).get("avatar") == SAMPLE_AVATAR,
              "a list 群头像已更新")
        check((await group_in_list(b, gid)).get("avatar") == SAMPLE_AVATAR,
              "b list 群头像已更新")

        drain_pushes(a)
        drain_pushes(b)
        reset = await a.call("groupAvatar", gid=gid, avatar="default")
        check(reset["group"].get("avatar") == "default", "恢复默认群头像响应")
        await wait_system_notice(b, gid, "恢复了默认群头像")
        await wait_system_notice(a, gid, "恢复了默认群头像")

        hist = (await a.call("history", kind="group", target=gid))["messages"]
        notices = [m for m in hist if m.get("from") == SYSTEM_FROM]
        check(len([m for m in notices if "新群名" in m.get("text", "")]) == 1,
              "历史仅含一条改名系统通知")
        check(any("更换了群头像" in m.get("text", "") for m in notices),
              "历史含更换群头像通知")
        check(any("恢复了默认群头像" in m.get("text", "") for m in notices),
              "历史含恢复默认群头像通知")
        check(all(m.get("name") == SYSTEM_NAME for m in notices),
              "系统通知发送者名为 system")
        check((await group_in_list(b, gid))["unread"] == 0,
              "系统通知不计入成员未读数")
        print("PASS group rename and avatar with system notices")
    finally:
        await close_all(a, b)


async def test_bot_rename_and_avatar_notices(url):
    a, b = MetaClient(url), MetaClient(url)
    await a.connect()
    await b.connect()
    try:
        await register(a, "ba")
        await register(b, "bb")
        gid = (await a.call("create", name=unique_name("v6b")))["group"]["gid"]
        await b.call("join", gid=gid)
        added = await a.call("addBot", gid=gid, name="小鱼", prompt="你是助手",
                             avatar="default")
        bid = added["bots"][0]["bid"]
        drain_pushes(a)
        drain_pushes(b)

        renamed = await a.call("renameBot", gid=gid, bid=bid, name="海星")
        check(isinstance(renamed.get("bots"), list), "renameBot 返回 bots 列表")
        check_no_notice_field(renamed, "renameBot")
        check([x.get("displayName") for x in renamed["bots"]] == ["海星 #1"],
              "renameBot 列表显示新名称")
        await wait_system_notice(a, gid, "小鱼 #1", "海星 #1")
        await wait_system_notice(b, gid, "小鱼 #1", "海星 #1")

        drain_pushes(a)
        drain_pushes(b)
        changed = await a.call("botAvatar", gid=gid, bid=bid, avatar=SAMPLE_AVATAR)
        check_no_notice_field(changed, "botAvatar")
        check(changed["bots"][0].get("avatar") == SAMPLE_AVATAR,
              "botAvatar 返回新头像")
        await wait_system_notice(a, gid, "更换了 AI", "海星 #1")
        await wait_system_notice(b, gid, "更换了 AI", "海星 #1")

        drain_pushes(a)
        drain_pushes(b)
        reset = await a.call("botAvatar", gid=gid, bid=bid, avatar="default")
        check_no_notice_field(reset, "botAvatar")
        check(reset["bots"][0].get("avatar") == "default", "botAvatar 恢复默认头像")
        await wait_system_notice(a, gid, "恢复了 AI", "默认头像")
        await wait_system_notice(b, gid, "恢复了 AI", "默认头像")

        mem = (await a.call("botMemory", gid=gid, bid=bid))["memory"]
        check(mem["activeMessages"] == 0, "系统通知不污染 AI 记忆活跃消息")
        check(mem["estimatedTokens"] == 0, "系统通知不增加 AI 记忆 token 估算")
        print("PASS bot rename and avatar notices")
    finally:
        await close_all(a, b)


async def test_private_ai_no_notices(url):
    a = MetaClient(url)
    await a.connect()
    try:
        await register(a, "pa")
        priv = await a.call("createPrivateBot", name="私密", prompt="p",
                            avatar="default")
        gid = priv["group"]["gid"]
        bid = priv["bots"][0]["bid"]
        renamed = await a.call("renameBot", gid=gid, bid=bid, name="新私密")
        check_no_notice_field(renamed, "renameBot")
        check(renamed["bots"][0].get("displayName") == "新私密", "私聊 AI 改名成功")
        changed = await a.call("botAvatar", gid=gid, bid=bid, avatar=SAMPLE_AVATAR)
        check_no_notice_field(changed, "botAvatar")
        check(changed["bots"][0].get("avatar") == SAMPLE_AVATAR, "私聊 AI 换头像成功")
        hist = (await a.call("history", kind="group", target=gid))["messages"]
        check(len(hist) == 0, "私聊 AI 改名/换头像不产生系统通知")
        print("PASS private AI no system notices")
    finally:
        await a.close()


async def run_all(url):
    await wait_ready(url)
    for fn in (test_rename_and_avatar_group,
               test_bot_rename_and_avatar_notices,
               test_private_ai_no_notices):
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
    print("v6 群组资料验收: 通过" if not failed else "v6 群组资料验收: 失败")
    return failed


if __name__ == "__main__":
    sys.exit(main())
