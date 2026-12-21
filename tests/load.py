"""RelayChat bench 广播负载测试。

可配置并发连接数、每连接发送速率、时长与消息文本大小，精确统计：
发送量、接收量、缺失、重复、吞吐、端到端 P50/P95/P99/最大值时延。

用法：
    python tests/load.py [--clients 20] [--rate 5] [--duration 10]
                         [--size 64] [--room NAME] [--url ...]

默认不调用付费 API，不启动服务（需先自行启动服务端）。
"""
from __future__ import annotations

import argparse
import asyncio
import json
import statistics
import sys
import time

from client import DEFAULT_URL, TEXT_MAX, ensure_server, now_ms, open_websocket, unique_room


class LoadClient:
    """单个负载客户端：join -> 等全部成员就绪 -> 按速率发送 -> 排水 -> 收尾。"""

    def __init__(self, idx, n, room, url, rate, k, size):
        self.idx = idx
        self.n = n
        self.name = f"u{idx:05d}"
        self.room = room
        self.url = url
        self.rate = rate
        self.k = k
        self.size = size
        self.ws = None
        self.sent = 0
        self.received = []          # (sender_idx, seq, send_ms, recv_ms)
        self.seen = set()           # 去重：每接收端已见的 (sender, seq)
        self.dups = 0
        self.errors = 0
        self.bytes_recv = 0
        self.users = []
        self.roster = asyncio.Event()
        self.expected_names = {f"u{i:05d}" for i in range(n)}

    def _text(self, seq, send_ms):
        base = f"bench {self.idx} {seq} {send_ms}"
        pad = self.size - len(base)
        if pad > 0:
            base += " " + "x" * pad
        return base[:TEXT_MAX]

    def _parse(self, text):
        try:
            parts = text.split()
            if parts[0] != "bench":
                return None
            return int(parts[1]), int(parts[2]), int(parts[3])
        except (IndexError, ValueError):
            return None

    def _check_roster(self):
        if set(self.users) == self.expected_names:
            self.roster.set()

    async def run(self, drain):
        self.ws = await open_websocket(self.url)
        await self.ws.send(json.dumps({"type": "join", "room": self.room, "name": self.name}))
        reader = asyncio.create_task(self._reader())
        try:
            await asyncio.wait_for(self.roster.wait(), timeout=20)
        except asyncio.TimeoutError:
            pass
        for seq in range(self.k):
            send_ms = now_ms()
            await self.ws.send(json.dumps({"type": "say", "text": self._text(seq, send_ms)}))
            self.sent += 1
            if seq != self.k - 1 and self.rate > 0:
                await asyncio.sleep(1.0 / self.rate)
        await asyncio.sleep(drain)
        reader.cancel()
        try:
            await reader
        except (asyncio.CancelledError, Exception):
            pass
        try:
            await self.ws.close()
        except Exception:
            pass

    async def _reader(self):
        try:
            async for raw in self.ws:
                self.bytes_recv += len(raw)
                try:
                    m = json.loads(raw)
                except (json.JSONDecodeError, TypeError):
                    continue
                t = m.get("type")
                if t in ("welcome", "users"):
                    self.users = list(m.get("users", []))
                    self._check_roster()
                elif t == "message":
                    recv_ms = now_ms()
                    parsed = self._parse(m.get("text", ""))
                    if parsed is None:
                        continue
                    sender, seq, send_ms = parsed
                    key = (sender, seq)
                    if key in self.seen:
                        self.dups += 1
                    else:
                        self.seen.add(key)
                    self.received.append((sender, seq, send_ms, recv_ms))
                elif t == "error":
                    self.errors += 1
        except Exception:
            pass


def pct(sorted_vals, p):
    """线性插值百分位。"""
    if not sorted_vals:
        return float("nan")
    if p >= 100:
        return sorted_vals[-1]
    k = (len(sorted_vals) - 1) * p / 100.0
    lo = int(k)
    hi = min(lo + 1, len(sorted_vals) - 1)
    frac = k - lo
    return sorted_vals[lo] * (1 - frac) + sorted_vals[hi] * frac


async def run_load(url=DEFAULT_URL, clients=20, rate=5.0, duration=10.0,
                   size=64, room=None):
    await ensure_server(url)
    n = max(1, int(clients))
    size = min(max(1, int(size)), TEXT_MAX)
    k = max(1, int(round(rate * duration)))
    room = room or unique_room("load")
    drain = max(2.0, min(10.0, duration * 0.2 + 2.0))
    objs = [LoadClient(i, n, room, url, rate, k, size) for i in range(n)]

    t_start = time.perf_counter()
    await asyncio.gather(*(c.run(drain) for c in objs))
    t_end = time.perf_counter()

    sent_total = sum(c.sent for c in objs)
    delivered = sum(len(c.received) for c in objs)
    unique_delivered = sum(len(c.seen) for c in objs)
    dups = sum(c.dups for c in objs)
    errors = sum(c.errors for c in objs)
    bytes_total = sum(c.bytes_recv for c in objs)

    # 自动判断服务端是否回显发送者自己，据此计算理论应收量。
    own_received = sum(1 for c in objs for s, _, _, _ in c.received if s == c.idx)
    self_echo = own_received >= 0.5 * sent_total
    receivers = n if self_echo else n - 1
    expected = sent_total * receivers
    missing = max(0, expected - unique_delivered)

    elapsed = max(t_end - t_start, 1e-9)
    lat = sorted(r_ms - s_ms for c in objs for _, _, s_ms, r_ms in c.received)

    return {
        "room": room,
        "clients": n,
        "rate_per_client": rate,
        "duration_s": duration,
        "messages_per_client": k,
        "self_echo": self_echo,
        "sent_total": sent_total,
        "delivered": delivered,
        "unique_delivered": unique_delivered,
        "expected": expected,
        "missing": missing,
        "duplicates": dups,
        "errors": errors,
        "elapsed_s": round(elapsed, 3),
        "throughput_msg_s": round(delivered / elapsed, 1),
        "throughput_mbps": round(bytes_total * 8 / elapsed / 1e6, 3),
        "latency_ms": {
            "p50": round(pct(lat, 50), 1),
            "p95": round(pct(lat, 95), 1),
            "p99": round(pct(lat, 99), 1),
            "max": round(pct(lat, 100), 1),
            "mean": round(statistics.fmean(lat), 1) if lat else float("nan"),
            "min": round(min(lat), 1) if lat else float("nan"),
        },
    }


def main(argv=None):
    ap = argparse.ArgumentParser(description="RelayChat 广播负载测试")
    ap.add_argument("--url", default=DEFAULT_URL)
    ap.add_argument("--clients", type=int, default=20, help="并发连接数")
    ap.add_argument("--rate", type=float, default=5.0, help="每连接每秒发送消息数")
    ap.add_argument("--duration", type=float, default=10.0, help="发送阶段时长（秒）")
    ap.add_argument("--size", type=int, default=64, help="消息文本负载长度（<=2000）")
    ap.add_argument("--room", default=None, help="固定房间名（默认自动生成）")
    args = ap.parse_args(argv)

    stats = asyncio.run(run_load(args.url, args.clients, args.rate, args.duration,
                                 args.size, args.room))
    lat = stats["latency_ms"]
    print("== RelayChat 广播负载 ==")
    print(f"房间 {stats['room']}  客户端 {stats['clients']}  "
          f"速率 {stats['rate_per_client']}/s/连接  时长 {stats['duration_s']}s  "
          f"每连接 {stats['messages_per_client']} 条")
    print(f"回显自己: {stats['self_echo']}  发送 {stats['sent_total']}  "
          f"理论应收 {stats['expected']}")
    print(f"实收 {stats['delivered']}  唯一 {stats['unique_delivered']}  "
          f"缺失 {stats['missing']}  重复 {stats['duplicates']}  错误 {stats['errors']}")
    print(f"耗时 {stats['elapsed_s']}s  吞吐 {stats['throughput_msg_s']} msg/s  "
          f"{stats['throughput_mbps']} Mbps")
    print(f"端到端时延(ms)  P50 {lat['p50']}  P95 {lat['p95']}  P99 {lat['p99']}  "
          f"max {lat['max']}  mean {lat['mean']}  min {lat['min']}")
    print("JSON:", json.dumps(stats, ensure_ascii=False))
    ok = stats["missing"] == 0 and stats["duplicates"] == 0 and stats["errors"] == 0
    return 0 if ok else 2


if __name__ == "__main__":
    sys.exit(main())
