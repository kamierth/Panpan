"""RelayChat V3 增量协议验收 —— 文件与机器人共享客户端与协议常量。

V3 复用 V2 的 /v2/ws 及请求/推送格式，新增 files（beginFile / partFile /
finishFile / readFile）与 bots（bots / addBot / removeBot / askBot）两组操作。
本模块在 V2Client 之上补充文件分块编码、上传/下载助手与 V3 协议常量，供
v3functional.py 使用。仅依赖标准库与 websockets（>=12，兼容 15）。Python 3.13。
"""
from __future__ import annotations

import base64

from v2client import DEFAULT_V2_URL, V2Client, check

# V3 复用 V2 网关地址；可用环境变量覆盖。
DEFAULT_V3_URL = DEFAULT_V2_URL

# ---- 文件协议常量（与 V3.md 一致）----
CHUNK_RAW = 24576                        # 每块原始字节数（标准 base64 后 32768 字符）。
FILE_SIZE_MIN = 1                        # 文件字节数下限。
FILE_SIZE_MAX = 8 * 1024 * 1024          # 8 MiB 上限。

# ---- 机器人协议常量（与 V3.md 一致）----
BOT_AVATAR_DEFAULT = "default"                       # 内置默认头像。
BOT_AVATAR_JPEG_PREFIX = "data:image/jpeg;base64,"   # 唯一允许的 data URL 前缀。
BOT_AVATAR_MAX = 16000                               # 头像字符串最长字符数。
PROMPT_MIN, PROMPT_MAX = 1, 1500                     # 提示词字符数范围。


def encode_chunks(raw: bytes):
    """把原始字节按 24576 字节分块并做标准 base64 编码（末块可短）。"""
    if not raw:
        return [""]
    return [
        base64.b64encode(raw[i:i + CHUNK_RAW]).decode("ascii")
        for i in range(0, len(raw), CHUNK_RAW)
    ]


def decode_chunks(chunks):
    """把 readFile 得到的 base64 块序列还原为原始字节。"""
    return b"".join(base64.b64decode(c) for c in chunks)


def chunk_count(size: int) -> int:
    """按字节总数计算分块数（ceil）。"""
    return (size + CHUNK_RAW - 1) // CHUNK_RAW


async def upload_file(c: V2Client, *, kind, target, name, raw: bytes, image: bool):
    """完整执行 beginFile -> partFile* -> finishFile，返回 (fid, finishFile 的 data)。"""
    size = len(raw)
    data = await c.call("beginFile", kind=kind, target=target, name=name,
                        size=size, image=image)
    fid = data["fid"]
    check(isinstance(fid, str) and fid, "beginFile 应返回非空 fid 字符串")
    for idx, chunk in enumerate(encode_chunks(raw)):
        await c.call("partFile", fid=fid, index=idx, chunk=chunk)
    return fid, await c.call("finishFile", fid=fid)


async def download_file(c: V2Client, fid: str, size: int) -> bytes:
    """逐块 readFile（index 从 0）并还原原始字节。"""
    parts = []
    for idx in range(chunk_count(size)):
        data = await c.call("readFile", fid=fid, index=idx)
        parts.append(data["chunk"])
    return decode_chunks(parts)
