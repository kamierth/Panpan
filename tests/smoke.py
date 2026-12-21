"""RelayChat bench 一键小规模冒烟测试。

先跑功能校验，再跑一个小规模负载（默认 3 连接、10 msg/s、2 秒），
任一失败返回非零退出码。不调用付费 API，不启动服务。
"""
from __future__ import annotations

import asyncio
import sys

import functional
import load
from client import DEFAULT_URL


async def main(url):
    print("== 功能校验 ==")
    results = await functional.run_functional(url, with_ai=False)
    failed = 0
    for r in results:
        status = "PASS" if r["ok"] else ("SKIP" if r["skip"] else "FAIL")
        print(f"[{status}] {r['name']}: {r['detail']}")
        if not r["ok"] and not r["skip"]:
            failed += 1

    print("\n== 小规模负载 ==")
    stats = await load.run_load(url, clients=3, rate=10.0, duration=2.0, size=32)
    lat = stats["latency_ms"]
    print(f"发送 {stats['sent_total']}  实收 {stats['delivered']}  缺失 {stats['missing']}  "
          f"重复 {stats['duplicates']}  错误 {stats['errors']}")
    print(f"吞吐 {stats['throughput_msg_s']} msg/s  时延 P50 {lat['p50']}ms  "
          f"P95 {lat['p95']}ms  P99 {lat['p99']}ms  max {lat['max']}ms")
    load_ok = (stats["missing"] == 0 and stats["duplicates"] == 0
               and stats["errors"] == 0)
    if not load_ok:
        print("负载冒烟失败")
        failed += 1

    print(f"\n冒烟结果: {'全部通过' if failed == 0 else f'{failed} 项失败'}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main(DEFAULT_URL)))
