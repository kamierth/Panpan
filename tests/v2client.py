"""RelayChat V2 账号聊天验收 —— 共享异步客户端与协议常量。

面向独立网关 /v2/ws：请求 {id,op,...参数} -> 成功 {type:"ok",id,op,data:{...}}
/ 失败 {type:"error",id,op,message}；服务端主动推送 {type:"message",message:Message}。
仅依赖标准库与 websockets（>=12，兼容 15）。Python 3.13。

"""
from __future__ import annotations

import asyncio
import json
import os
import random
import time

# V2 网关地址，可用环境变量覆盖。
DEFAULT_V2_URL = os.environ.get("RELAYCHAT_V2_URL", "ws://127.0.0.1:8090/v2/ws")

MAX_FRAME = 2 ** 21


async def open_websocket(url: str = DEFAULT_V2_URL, open_timeout: float = 10.0):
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


# 与 V2.md 一致的字段限制。
NAME_MIN, NAME_MAX = 1, 24
TEXT_MIN, TEXT_MAX = 1, 2000
PASSWORD_MIN, PASSWORD_MAX = 8, 128
ID_MAX = 64
HISTORY_DEFAULT = 50

# avatar 仅允许的资源名 user_01..user_06。
AVATARS = [f"user_{i:02d}" for i in range(1, 7)]


def check(cond, msg):
    if not cond:
        raise AssertionError(msg)


def unique_name(prefix="qa"):
    """生成本次运行唯一且合法的账号/群名（1-24 字）。"""
    tag = f"{random.randrange(1 << 24):06x}"
    return f"{prefix}-{tag}"[:NAME_MAX]


def make_password(seed):
    """返回 8-128 字节内的合法随机密码。"""
    return f"pw-{seed}"[:PASSWORD_MAX]


async def ensure_server_v2(url=DEFAULT_V2_URL):
    """连通性预检：无法连接时给出可读报错。"""
    try:
        ws = await open_websocket(url, open_timeout=5.0)
        await close_ws(ws)
    except Exception as exc:
        raise ConnectionError(
            f"无法连接 V2 服务端 {url}，请先启动 RelayChat（/v2/ws）。原始错误: {exc}"
        ) from exc


class V2Client:
    """按请求 id 关联响应的 V2 客户端；推送帧进入独立队列，供测试按需读取。"""

    def __init__(self, url=DEFAULT_V2_URL):
        self.url = url
        self.ws = None
        self.user = None
        self._next_id = 0
        self._pending: dict = {}
        self._pushes: asyncio.Queue = asyncio.Queue()
        self._reader: asyncio.Task | None = None

    async def connect(self, timeout=10.0):
        self.ws = await open_websocket(self.url, open_timeout=timeout)
        self._reader = asyncio.create_task(self._read_loop())
        return self.ws

    async def _read_loop(self):
        try:
            async for raw in self.ws:
                try:
                    if isinstance(raw,bytes):
                        n = raw[0]
                        assert 1 <= n <= 64 and n+1 < len(raw)
                        frame = dict(id=raw[1:1+n].decode(),type="ok",op="readFile",data={"block":raw[1+n:]})
                    else:
                        frame = json.loads(raw)
                except (json.JSONDecodeError, TypeError):
                    frame = {"type": "_bad_json"}
                if frame.get("type") in ("ok", "error"):
                    fut = self._pending.pop(frame.get("id"), None)
                    if fut is not None and not fut.done():
                        fut.set_result(frame)
                elif frame.get("type") != "groupChanged":
                    await self._pushes.put(frame)
        except Exception:
            pass
        finally:
            for fut in self._pending.values():
                if not fut.done():
                    fut.set_exception(ConnectionError("connection closed"))
            self._pending.clear()
            await self._pushes.put(None)

    async def request(self, op, timeout=10.0, **params):
        """发送请求并等待对应 id 的 ok/error 帧（返回原始帧）。"""
        self._next_id += 1
        rid = str(self._next_id)
        fut = asyncio.get_running_loop().create_future()
        self._pending[rid] = fut
        payload = {"id": rid, "op": op}
        payload.update(params)
        await self.ws.send(json.dumps(payload, ensure_ascii=False))
        return await asyncio.wait_for(fut, timeout)

    async def call(self, op, timeout=10.0, **params):
        """成功返回 data；业务 error 抛 AssertionError。"""
        resp = await self.request(op, timeout=timeout, **params)
        if resp.get("type") == "error":
            raise AssertionError(f"{op} 返回 error: {resp.get('message')}")
        check(resp.get("type") == "ok", f"{op} 返回异常帧: {resp}")
        return resp.get("data")

    async def expect_error(self, op, timeout=10.0, **params):
        """断言返回 error 帧并返回中文 message。"""
        resp = await self.request(op, timeout=timeout, **params)
        check(resp.get("type") == "error", f"{op} 应返回 error，实际 {resp}")
        return resp.get("message", "")

    async def wait_push(self, predicate, timeout=10.0):
        """读取满足 predicate 的推送帧；超时返回 None，连接关闭抛异常。"""
        deadline = time.monotonic() + timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                return None
            try:
                frame = await asyncio.wait_for(self._pushes.get(), remaining)
            except asyncio.TimeoutError:
                return None
            if frame is None:
                raise ConnectionError("connection closed while waiting for push")
            if predicate(frame):
                return frame

    async def wait_message(self, predicate, timeout=10.0):
        """读取满足 predicate 的 message 推送（predicate 作用于 Message）。"""
        return await self.wait_push(
            lambda f: f.get("type") == "message" and predicate(f.get("message")),
            timeout,
        )

    async def close(self):
        await close_ws(self.ws)
        if self._reader is not None:
            self._reader.cancel()
            try:
                await self._reader
            except Exception:
                pass

    async def __aenter__(self):
        await self.connect()
        return self

    async def __aexit__(self, *exc):
        await self.close()
