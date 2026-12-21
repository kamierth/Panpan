"""RelayChat bench —— 共享的异步 WebSocket 客户端与协议常量。

仅依赖标准库与 ``websockets``（>= 12）。Python 3.13。
"""
from __future__ import annotations

import asyncio
import json
import os
import random
import time

# 服务端地址，可用环境变量 RELAYCHAT_URL 覆盖。
DEFAULT_URL = os.environ.get("RELAYCHAT_URL", "ws://127.0.0.1:8090/ws")

# 与 PROTOCOL.md 一致的字段长度限制。
ROOM_MIN, ROOM_MAX = 1, 24
NAME_MIN, NAME_MAX = 1, 24
TEXT_MIN, TEXT_MAX = 1, 2000
ROLE_MIN, ROLE_MAX = 1, 24
PROMPT_MIN, PROMPT_MAX = 1, 1500
HISTORY_LIMIT = 100

# 客户端单帧接收上限（服务端限制帧大小，客户端放开到 2 MiB 以免误伤自身）。
MAX_FRAME = 2 ** 21


def now_ms() -> int:
    """Unix 毫秒时间戳。"""
    return int(time.time() * 1000)


def unique_room(prefix: str = "bench") -> str:
    """生成本次运行唯一的房间名（<= 24 字符），避免历史残留互相污染。"""
    tag = f"{random.randrange(1 << 24):06x}"
    return f"{prefix[:8]}-{tag}"[:ROOM_MAX]


async def open_websocket(url: str = DEFAULT_URL, open_timeout: float = 10.0):
    """兼容 websockets 12/13/14/15 的连接函数。"""
    try:
        from websockets.asyncio.client import connect
    except ImportError:  # 老版本 websockets
        import websockets

        return await websockets.connect(url, max_size=MAX_FRAME, open_timeout=open_timeout)

    return await connect(url, max_size=MAX_FRAME, open_timeout=open_timeout)


async def close_ws(ws) -> None:
    """安全关闭一个裸 websocket（连接可能已被服务端关闭）。"""
    if ws is None:
        return
    try:
        await ws.close()
    except Exception:
        pass


async def ensure_server(url: str = DEFAULT_URL) -> None:
    """连通性预检：无法连接时给出可读的报错。"""
    try:
        ws = await open_websocket(url, open_timeout=5.0)
        await close_ws(ws)
    except Exception as exc:
        raise ConnectionError(
            f"无法连接服务端 {url}，请先启动 RelayChat（默认监听 127.0.0.1:8090）。"
            f"原始错误: {exc}"
        ) from exc


class RelayClient:
    """高层客户端：连接 -> join -> 维护接收队列，供功能测试使用。"""

    def __init__(self, room: str, name: str, url: str = DEFAULT_URL):
        self.room = room
        self.name = name
        self.url = url
        self.ws = None
        self.welcome = None
        self._queue: asyncio.Queue = asyncio.Queue()
        self._reader: asyncio.Task | None = None
        self._received_frames = 0

    async def connect(self, timeout: float = 10.0):
        self.ws = await asyncio.wait_for(open_websocket(self.url), timeout)
        self._reader = asyncio.create_task(self._read_loop())
        await self.send_json({"type": "join", "room": self.room, "name": self.name})
        self.welcome = await self.recv_type("welcome", timeout=timeout)
        return self.welcome

    async def _read_loop(self):
        try:
            async for raw in self.ws:
                self._received_frames += 1
                try:
                    msg = json.loads(raw)
                except (json.JSONDecodeError, TypeError):
                    msg = {"type": "_bad_json", "message": "invalid json frame"}
                await self._queue.put(msg)
        finally:
            await self._queue.put(None)  # EOF 哨兵

    async def send_json(self, obj: dict):
        await self.ws.send(json.dumps(obj, ensure_ascii=False))

    async def recv(self, timeout: float = 10.0):
        return await asyncio.wait_for(self._queue.get(), timeout)

    async def recv_type(self, type_: str, timeout: float = 10.0):
        """取下一帧指定 type 的消息，跳过其它 type（如 users 广播）。"""
        deadline = time.monotonic() + timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise asyncio.TimeoutError(f"waiting for '{type_}' timed out")
            msg = await self.recv(timeout=remaining)
            if msg is None:
                raise ConnectionError(f"connection closed while waiting for '{type_}'")
            if msg.get("type") == type_:
                return msg

    async def wait_until(self, predicate, timeout: float = 10.0):
        """读到满足 predicate 的一帧并返回；超时返回 None。"""
        deadline = time.monotonic() + timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                return None
            try:
                msg = await self.recv(timeout=remaining)
            except asyncio.TimeoutError:
                return None
            if msg is None:
                raise ConnectionError("connection closed before predicate timeout")
            if predicate(msg):
                return msg

    async def wait_for_users(self, names: set, timeout: float = 10.0):
        """等待成员列表覆盖给定昵称集合（接受 welcome 或 users 帧）。"""
        def pred(msg):
            if msg.get("type") not in ("users", "welcome"):
                return False
            return set(msg.get("users", [])) >= names

        return await self.wait_until(pred, timeout)

    async def close(self):
        await close_ws(self.ws)
        if self._reader is not None:
            self._reader.cancel()
            try:
                await self._reader
            except (asyncio.CancelledError, Exception):
                pass

    async def __aenter__(self):
        await self.connect()
        return self

    async def __aexit__(self, *exc):
        await self.close()
