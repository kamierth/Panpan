"""RelayChat bench 功能校验：同房、隔离、历史、错误、可选真实 AI。

用法：
    python tests/functional.py [--url ws://127.0.0.1:8090/ws] [--with-ai]

默认不触发任何付费 AI 调用。--with-ai 且服务端 aiReady 时才发送 ask，
可能产生真实 API 费用。
"""
from __future__ import annotations

import argparse
import asyncio
import json
import sys

from client import (
    DEFAULT_URL,
    HISTORY_LIMIT,
    NAME_MAX,
    PROMPT_MAX,
    ROOM_MAX,
    TEXT_MAX,
    RelayClient,
    close_ws,
    ensure_server,
    open_websocket,
    unique_room,
)


async def try_join(room, name, url=DEFAULT_URL, timeout=5.0):
    """裸连接并 join，返回 (ws, 首个服务端帧或 None)。用于测试被拒绝的 join。"""
    ws = await open_websocket(url)
    await ws.send(json.dumps({"type": "join", "room": room, "name": name}))
    try:
        raw = await asyncio.wait_for(ws.recv(), timeout)
        return ws, json.loads(raw)
    except Exception:
        return ws, None


def check(cond, msg):
    if not cond:
        raise AssertionError(msg)


# ---- 测试用例 ----

async def test_welcome_fields(url):
    room, name = unique_room("w"), "alice"
    async with RelayClient(room, name, url) as c:
        w = c.welcome
        check(w["type"] == "welcome", "welcome.type 应为 welcome")
        check(w["room"] == room, "welcome.room 与加入房间一致")
        check(w["name"] == name, "welcome.name 与昵称一致")
        check(isinstance(w.get("aiReady"), bool), "welcome.aiReady 是布尔")
        check(isinstance(w.get("users"), list), "welcome.users 是数组")
        check(name in w["users"], "welcome.users 含自己")
        check(isinstance(w.get("history"), list), "welcome.history 是数组")
        check(isinstance(w.get("ts"), int), "welcome.ts 是毫秒时间戳")


async def test_same_room_broadcast(url):
    room, a_name, b_name = unique_room("same"), "alice", "bob"
    a = RelayClient(room, a_name, url)
    b = RelayClient(room, b_name, url)
    try:
        await a.connect()
        await b.connect()
        both = {a_name, b_name}
        check(await a.wait_for_users(both) is not None, "a 应看到双方成员")
        check(await b.wait_for_users(both) is not None, "b 应看到双方成员")
        text = "hello 中文输入法测试"
        await a.send_json({"type": "say", "text": text})
        got = await b.wait_until(
            lambda m: m.get("type") == "message" and m.get("name") == a_name,
            timeout=5.0,
        )
        check(got is not None, "b 应收到 a 的消息")
        check(got["text"] == text, "消息文本一致")
        check(got["kind"] == "human", "kind 应为 human")
        check(got["role"] == "", "普通聊天 role 应为空串")
        check(isinstance(got.get("id"), str) and got["id"], "消息有非空 id")
        check(isinstance(got.get("ts"), int), "消息 ts 是毫秒时间戳")
    finally:
        await a.close()
        await b.close()


async def test_room_isolation(url):
    ra, rb = unique_room("isoA"), unique_room("isoB")
    a = RelayClient(ra, "alice", url)
    b = RelayClient(rb, "bob", url)
    try:
        await a.connect()
        await b.connect()
        check(set(b.welcome["users"]) == {"bob"}, "b 的成员列表不应含 alice")
        await a.send_json({"type": "say", "text": "should not cross"})
        leak = await b.wait_until(
            lambda m: m.get("type") == "message" and m.get("name") == "alice",
            timeout=1.2,
        )
        check(leak is None, "a 的消息不应泄露到 b 房间")
    finally:
        await a.close()
        await b.close()


async def test_history(url):
    room = unique_room("hist")
    msgs = [f"m{i}" for i in range(5)]
    c = RelayClient(room, "charlie", url)
    try:
        await c.connect()
        for t in msgs:
            await c.send_json({"type": "say", "text": t})
        check(await c.wait_until(lambda m: m.get("text") == msgs[-1]), "未收到最后一条消息")
        d = RelayClient(room, "dave", url)
        await d.connect()
        hist = [m for m in d.welcome.get("history", []) if m.get("type") == "message"]
        texts = [m.get("text") for m in hist]
        check(texts == msgs, f"history 应按序包含 {msgs}，实际 {texts}")
    finally:
        await c.close()
        if "d" in locals():
            await d.close()


async def test_history_cap(url):
    room = unique_room("hcap")
    n = HISTORY_LIMIT + 5
    c = RelayClient(room, "charlie", url)
    try:
        await c.connect()
        for i in range(n):
            await c.send_json({"type": "say", "text": f"m{i}"})
        check(await c.wait_until(lambda m: m.get("text") == f"m{n-1}"), "未收到最后一条消息")
        d = RelayClient(room, "dave", url)
        await d.connect()
        hist = [m for m in d.welcome.get("history", []) if m.get("type") == "message"]
        check(len(hist) == HISTORY_LIMIT, f"history 上限 {HISTORY_LIMIT}，实际 {len(hist)}")
        check(hist[0]["text"] == f"m{n - HISTORY_LIMIT}", "history 应丢弃最旧消息")
        check(hist[-1]["text"] == f"m{n - 1}", "history 应保留最新消息")
    finally:
        await c.close()
        if "d" in locals():
            await d.close()


async def test_error_invalid_join(url):
    cases = [
        ("", "alice", "空房间名"),
        ("r" * (ROOM_MAX + 1), "alice", "房间名过长"),
        (unique_room("e"), "", "空昵称"),
        (unique_room("e"), "n" * (NAME_MAX + 1), "昵称过长"),
    ]
    for room, name, why in cases:
        ws, first = await try_join(room, name, url)
        check(first is not None and first.get("type") == "error",
              f"{why} 应返回 error，实际 {first}")
        await close_ws(ws)


async def test_error_duplicate_name(url):
    room = unique_room("dup")
    a = RelayClient(room, "alice", url)
    try:
        await a.connect()
        ws, first = await try_join(room, "alice", url)
        check(first is not None and first.get("type") == "error", "同房重名应返回 error")
        await close_ws(ws)
        # alice 不应受到任何影响（不依赖服务端是否回显自己）。
        await a.send_json({"type": "say", "text": "still alive"})
        err = await a.wait_until(lambda m: m.get("type") == "error", timeout=1.0)
        check(err is None, "重名被拒后原成员不应收到错误")
    finally:
        await a.close()


async def test_error_bad_say(url):
    room = unique_room("esay")
    async with RelayClient(room, "alice", url) as c:
        await c.send_json({"type": "say", "text": ""})
        e = await c.recv_type("error", timeout=5.0)
        check(e.get("message"), "空文本应返回 error.message")
        await c.send_json({"type": "say", "text": "x" * (TEXT_MAX + 1)})
        e = await c.recv_type("error", timeout=5.0)
        check(e.get("message"), "超长文本应返回 error.message")


async def test_error_bad_ask(url):
    room = unique_room("eask")
    async with RelayClient(room, "alice", url) as c:
        # 这些都会被服务端校验拒绝，不会触发任何 AI 调用。
        await c.send_json({"type": "ask", "text": "", "role": "r", "prompt": "p"})
        check((await c.recv_type("error", timeout=5.0)).get("message"), "ask 空文本应报错")
        await c.send_json({"type": "ask", "text": "t", "role": "", "prompt": "p"})
        check((await c.recv_type("error", timeout=5.0)).get("message"), "ask 空角色应报错")
        await c.send_json({"type": "ask", "text": "t", "role": "r",
                           "prompt": "p" * (PROMPT_MAX + 1)})
        check((await c.recv_type("error", timeout=5.0)).get("message"), "ask 超长 prompt 应报错")


async def test_ai_flow(url):
    """可选真实 AI：仅 --with-ai 且 aiReady 时运行，会产生 API 费用。"""
    loop = asyncio.get_running_loop()
    room = unique_room("ai")
    role = "计算器"
    question = "1+1 等于几？"
    prompt = "你是计算器，只输出一个数字答案。"
    async with RelayClient(room, "alice", url) as c:
        if not c.welcome.get("aiReady"):
            return "SKIP: aiReady=false"
        await c.send_json({"type": "ask", "text": question, "role": role, "prompt": prompt})
        deadline = loop.time() + 90
        question_seen = ai_seen = False
        while loop.time() < deadline:
            m = await c.wait_until(lambda x: x.get("type") == "message",
                                   timeout=deadline - loop.time())
            if m is None:
                break
            if m.get("kind") == "question":
                check(m["name"] == "alice", "question.name 应为提问者")
                check(m["role"] == role, "question.role 应为角色名")
                check(m["text"] == question, "question.text 应为原问题")
                question_seen = True
            elif m.get("kind") == "ai":
                check(m["name"] == role, "ai.name 应等于角色名")
                check(m["role"] == role, "ai.role 应等于角色名")
                check(bool(m.get("text")), "ai 应有回答文本")
                ai_seen = True
            if question_seen and ai_seen:
                return "OK"
        check(question_seen, "未收到 question 广播")
        check(ai_seen, "未收到 ai 广播")


TESTS = [
    ("welcome 字段", test_welcome_fields),
    ("同房广播", test_same_room_broadcast),
    ("房间隔离", test_room_isolation),
    ("历史记录", test_history),
    ("历史 100 条上限", test_history_cap),
    ("非法 join 报错", test_error_invalid_join),
    ("同房重名报错", test_error_duplicate_name),
    ("非法 say 报错", test_error_bad_say),
    ("非法 ask 报错", test_error_bad_ask),
]


async def run_functional(url=DEFAULT_URL, with_ai=False):
    await ensure_server(url)
    results = []
    for name, fn in TESTS:
        try:
            detail = await fn(url)
            results.append({"name": name, "ok": True, "skip": False, "detail": detail or "OK"})
        except Exception as exc:  # noqa: BLE001
            results.append({"name": name, "ok": False, "skip": False,
                            "detail": f"{type(exc).__name__}: {exc}"})
    if with_ai:
        try:
            detail = await test_ai_flow(url)
            skip = str(detail).startswith("SKIP")
            results.append({"name": "真实 AI（可选）", "ok": detail == "OK",
                            "skip": skip, "detail": detail})
        except Exception as exc:  # noqa: BLE001
            results.append({"name": "真实 AI（可选）", "ok": False, "skip": False,
                            "detail": f"{type(exc).__name__}: {exc}"})
    return results


def main(argv=None):
    ap = argparse.ArgumentParser(description="RelayChat 功能校验")
    ap.add_argument("--url", default=DEFAULT_URL, help="WebSocket 地址")
    ap.add_argument("--with-ai", action="store_true",
                    help="启用真实 AI 测试（可能产生 API 费用）")
    args = ap.parse_args(argv)
    results = asyncio.run(run_functional(args.url, args.with_ai))
    failed = skipped = 0
    for r in results:
        status = "PASS" if r["ok"] else ("SKIP" if r["skip"] else "FAIL")
        print(f"[{status}] {r['name']}: {r['detail']}")
        if r["skip"]:
            skipped += 1
        elif not r["ok"]:
            failed += 1
    passed = sum(1 for r in results if r["ok"])
    print(f"功能校验: {passed} 通过, {failed} 失败, {skipped} 跳过")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
