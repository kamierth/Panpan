"""RelayChat V7 非流式回复与多模态视觉协议验收（/v2/ws）。

覆盖：supportsVision 能力标记、AI 私聊图片上传与非图片拒绝、
群聊视觉校验（不支持视觉/非图片/跨群/非成员）以及 --live 非流式回复。
默认不调用付费 AI，仅 --live 时发起真实模型调用。

测试自身负责在 WSL 中启动测试服务（端口 8091、临时 SQLite DB + 临时密钥库），
结束后终止服务进程并清理临时文件。
"""
from __future__ import annotations

import asyncio
import base64
import json
import os
import socket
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
from v3client import upload_file

URL = os.getenv("RELAY_TEST_URL", "ws://127.0.0.1:8091/v2/ws")
BIN = os.getenv("RELAY_BIN", "~/relaychat-build/relaychat")

# 1x1 透明像素 PNG（70 字节，合法 PNG 数据）。
TINY_PNG = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg=="
)


class StreamClient(V2Client):
    """保留 message / error 推送的客户端。"""

    KEEP_TYPES = {"message", "error"}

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
                elif frame.get("type") in self.KEEP_TYPES:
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


def tcp_open(host: str, port: int, timeout: float = 0.5) -> bool:
    try:
        with socket.create_connection((host, port), timeout=timeout):
            return True
    except OSError:
        return False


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


async def save_config(client: V2Client, name: str, provider: str, model: str) -> str:
    """用占位密钥保存配置，仅用于能力判定，不调用真实接口。"""
    result = await client.call(
        "saveConfig",
        name=name,
        provider=provider,
        model=model,
        effort="none",
        key="test-dummy-key-123",
    )
    return next(c["cid"] for c in result["configs"]
                if c["name"] == name and c["provider"] == provider
                and c["model"] == model)


async def add_bot(owner: V2Client, gid: str, name: str, cid: str = "") -> str:
    bots = (await owner.call(
        "addBot",
        gid=gid,
        name=name,
        prompt="你是视觉测试助手",
        avatar="default",
        cid=cid,
    ))["bots"]
    return bots[-1]["bid"]


async def close_all(*clients: V2Client) -> None:
    for c in clients:
        await c.close()


async def test_supports_vision_flags(url):
    a = StreamClient(url)
    await a.connect()
    try:
        await register(a, "va")
        cids = {
            "deepseek_flash": await save_config(a, "v7-ds-flash", "deepseek", "deepseek-flash"),
            "deepseek_pro": await save_config(a, "v7-ds-pro", "deepseek", "deepseek-v4-pro"),
            "deepseek_chat": await save_config(a, "v7-ds-chat", "deepseek", "deepseek-chat"),
            "gemini": await save_config(a, "v7-gemini", "gemini", "gemini-2.5-flash"),
            "doubao": await save_config(a, "v7-doubao", "doubao", "doubao-seed-2-1-lite-260915"),
            "gpt4o": await save_config(a, "v7-gpt4o", "openai", "gpt-4o-mini"),
            "gpt35": await save_config(a, "v7-gpt35", "openai", "gpt-3.5-turbo"),
        }
        gid = (await a.call("create", name=unique_name("v7v")))["group"]["gid"]
        bids = {
            "default": await add_bot(a, gid, "bot-default", ""),
            "deepseek_flash": await add_bot(a, gid, "bot-ds-flash", cids["deepseek_flash"]),
            "deepseek_pro": await add_bot(a, gid, "bot-ds-pro", cids["deepseek_pro"]),
            "deepseek_chat": await add_bot(a, gid, "bot-ds-chat", cids["deepseek_chat"]),
            "gemini": await add_bot(a, gid, "bot-gemini", cids["gemini"]),
            "doubao": await add_bot(a, gid, "bot-doubao", cids["doubao"]),
            "gpt4o": await add_bot(a, gid, "bot-gpt4o", cids["gpt4o"]),
            "gpt35": await add_bot(a, gid, "bot-gpt35", cids["gpt35"]),
        }
        rows = {b["bid"]: b for b in (await a.call("bots", gid=gid))["bots"]}
        expected = {
            "default": True,
            "deepseek_flash": True,
            "deepseek_pro": False,
            "deepseek_chat": False,
            "gemini": True,
            "doubao": True,
            "gpt4o": True,
            "gpt35": False,
        }
        for label, want in expected.items():
            bot = rows.get(bids[label])
            check(bot is not None, f"bots 缺少 {label} 机器人")
            check("supportsVision" in bot, f"{label} 缺少 supportsVision 字段")
            check(bot["supportsVision"] is want,
                  f"{label} supportsVision 应为 {want}，实际 {bot.get('supportsVision')}")
        print("PASS supportsVision flags")
    finally:
        await a.close()


async def test_private_ai_image_upload(url):
    a = StreamClient(url)
    await a.connect()
    try:
        await register(a, "vp")
        legacy_cid = await save_config(a, "v7-legacy-text", "deepseek", "deepseek-chat")
        priv = await a.call("createPrivateBot", name=unique_name("v7p"),
                            prompt="私聊视觉测试", avatar="default", cid=legacy_cid)
        gid = priv["group"]["gid"]
        bid = priv["bots"][0]["bid"]

        error = await a.expect_error("beginFile", kind="group", target=gid,
                                     name="test.txt", size=32, image=False)
        check("AI 私聊" in error, f"私聊 AI 应拒绝非图片文件: {error}")

        fid, finished = await upload_file(
            a, kind="group", target=gid, name="pixel.png", raw=TINY_PNG, image=True)
        check(isinstance(fid, str) and fid, "私聊 AI 图片上传应返回 fid")
        check(finished["message"]["file"]["image"] is True, "finishFile 应标记 image=True")

        error = await a.expect_error("askBot", gid=gid, bid=bid, imageFid=fid, text="")
        check("不支持多模态" in error, f"纯文本 deepseek-chat 应拒绝图片: {error}")
        print("PASS private AI image upload and vision validation")
    finally:
        await a.close()


async def test_group_vision_validation(url):
    a, b = StreamClient(url), StreamClient(url)
    await a.connect()
    await b.connect()
    try:
        await register(a, "ga")
        await register(b, "gb")
        g1 = (await a.call("create", name=unique_name("v7g1")))["group"]["gid"]
        g2 = (await a.call("create", name=unique_name("v7g2")))["group"]["gid"]
        await b.call("join", gid=g1)

        gemini_cid = await save_config(a, "v7-gemini-g", "gemini", "gemini-2.5-flash")
        legacy_cid = await save_config(a, "v7-gpt35-g", "openai", "gpt-3.5-turbo")
        gemini_bid = await add_bot(a, g1, "视觉", gemini_cid)
        text_bid = await add_bot(a, g1, "文本", legacy_cid)
        rows = {x["bid"]: x for x in (await a.call("bots", gid=g1))["bots"]}
        check(rows[gemini_bid]["supportsVision"] is True, "Gemini bot 应支持视觉")
        check(rows[text_bid]["supportsVision"] is False, "gpt-3.5-turbo bot 不应支持视觉")

        fid_png1, _ = await upload_file(
            a, kind="group", target=g1, name="pic1.png", raw=TINY_PNG, image=True)
        fid_txt1, _ = await upload_file(
            a, kind="group", target=g1, name="note.txt", raw=b"hello vision", image=False)
        fid_png2, _ = await upload_file(
            a, kind="group", target=g2, name="pic2.png", raw=TINY_PNG, image=True)

        error = await a.expect_error("askBot", gid=g1, bid=text_bid,
                                     imageFid=fid_png1, text="看看")
        check("不支持多模态" in error, f"gpt-3.5-turbo 应拒绝图片: {error}")

        error = await a.expect_error("askBot", gid=g1, bid=gemini_bid,
                                     imageFid=fid_txt1, text="看看")
        check(bool(error), "Gemini 应拒绝非图片附件")

        error = await a.expect_error("askBot", gid=g1, bid=gemini_bid,
                                     imageFid=fid_png2, text="看看")
        check(bool(error), "Gemini 应拒绝跨群图片")

        error = await b.expect_error("askBot", gid=g1, bid=gemini_bid,
                                     imageFid=fid_png2, text="看看")
        check(bool(error), "非 g2 成员不得在 g1 使用 g2 图片")
        print("PASS group vision validation")
    finally:
        await close_all(a, b)


async def test_live_non_streaming_reply(url):
    a = StreamClient(url)
    await a.connect()
    try:
        await register(a, "vl")
        priv = await a.call("createPrivateBot", name=unique_name("v7live"),
                            prompt="请简洁回答用户问题", avatar="default")
        gid = priv["group"]["gid"]
        bid = priv["bots"][0]["bid"]

        await a.call("askBot", gid=gid, bid=bid, text="用一句话介绍熊猫", timeout=60)
        frame = await a.wait_push(
            lambda f: f.get("type") == "message"
            and str(f.get("message", {}).get("from")) == f"-{bid}",
            timeout=120,
        )
        check(frame is not None, "未收到 AI 回复消息推送")
        answer = frame.get("message", {}).get("text", "")
        check(isinstance(answer, str) and answer.strip() != "", "AI 回复文本为空")

        history = (await a.call("history", kind="group", target=gid))["messages"]
        replies = [m for m in history if str(m.get("from")) == f"-{bid}"]
        check(bool(replies), "history 未包含 AI 回复")
        check(answer.strip() == replies[-1].get("text", "").strip(),
              "推送回复与 history 持久化回复不一致")
        print("PASS live non-streaming reply")
    finally:
        await a.close()


async def run_all(url):
    await wait_ready(url)
    for fn in (test_supports_vision_flags, test_private_ai_image_upload,
               test_group_vision_validation):
        await fn(url)
        print(f"  ok {fn.__name__}")
    if "--live" in sys.argv:
        await test_live_non_streaming_reply(url)
        print(f"  ok {test_live_non_streaming_reply.__name__}")


def main():
    tmpdir = wsl("mktemp -d")
    if not tmpdir:
        print("无法创建 WSL 临时目录")
        return 1
    db = f"{tmpdir}/chat.sqlite3"
    keys = f"{tmpdir}/keys.sqlite3"
    env_prefix = f"RELAY_DB={db} RELAY_KEYS={keys} "
    if "--live" in sys.argv:
        proxy = os.getenv("https_proxy") or os.getenv("HTTPS_PROXY")
        if not proxy and tcp_open("127.0.0.1", 7890):
            proxy = "http://127.0.0.1:7890"
        if proxy:
            env_prefix = f"https_proxy={proxy} " + env_prefix
    server = subprocess.Popen(
        ["wsl.exe", "-e", "bash", "-lc",
         f"{env_prefix}{BIN} --test-server "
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
    print("v7 流式与视觉验收: 通过" if not failed else "v7 流式与视觉验收: 失败")
    return failed


if __name__ == "__main__":
    sys.exit(main())
