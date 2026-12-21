# RelayChat bench 测试（tests/）

RelayChat 轻聊的 bench 分工：真实 WebSocket 协议校验 + 可配置广播负载测试 + 一键冒烟。
本目录只包含测试代码与说明，**不启动服务、默认不调用付费 API、无假数据**。

## 依赖与环境

- Python 3.13
- `pip install "websockets>=12"`（仅此一个第三方依赖）
- 先启动服务端（由 `server` 分工构建，默认监听 `127.0.0.1:8090`，同源路径 `/ws`）

服务端地址可用环境变量覆盖：`RELAYCHAT_URL`（默认 `ws://127.0.0.1:8090/ws`）。

## 文件说明

| 文件 | 作用 |
| --- | --- |
| `client.py` | 共享的异步 WebSocket 客户端、协议常量、连通性预检 |
| `functional.py` | 功能校验：同房、隔离、历史、错误、可选真实 AI |
| `load.py` | 广播负载测试：并发/速率/时长可配，精确统计缺失、重复、吞吐、时延 |
| `smoke.py` | 一键小规模冒烟（功能校验 + 3 连接微型负载） |

## 快速开始

```bash
python tests/smoke.py          # 一键冒烟，全通过则退出码 0
python tests/functional.py     # 只跑功能校验
python tests/load.py           # 默认负载：20 连接 × 5 msg/s × 10s
```

## 功能校验覆盖点（functional.py）

- `welcome` 字段完整性（room/name/aiReady/users/history/ts）
- 同房广播：成员列表互通、消息文本/kind/role/id/ts 正确
- 房间隔离：不同房间成员与消息互不可见
- 历史：新成员 welcome 携带按序历史；历史上限 100 条（丢弃最旧）
- 错误：非法 join（空/超长房间名、空/超长昵称）、同房重名、空/超长 say、空/超长 ask 均返回 `error`
- 可选真实 AI：见下文

## 负载测试（load.py）

```bash
python tests/load.py --clients 20 --rate 5 --duration 10 --size 64 [--room 房间名]
```

- `--clients`：并发连接数（同一房间）
- `--rate`：每连接每秒发送消息数（0 表示尽最快发送）
- `--duration`：发送阶段时长（秒）
- `--size`：消息文本负载长度（上限 2000）
- `--room`：固定房间名，默认自动生成唯一房间避免污染

统计口径：

- **发送量 / 实收量 / 唯一量**：每条消息在文本内嵌 `bench <发送者序号> <序号> <发送毫秒>` 标记，
  接收端据此精确去重与识别来源。
- **缺失**：`理论应收 − 唯一实收`。理论应收自动判断服务端是否回显发送者自己
  （`self_echo` 字段），避免口径歧义。
- **重复**：同一 `(发送者, 序号)` 在同一接收端出现多次的次数。
- **吞吐**：`实收条数 / 耗时` 与 `Mbps`（按接收字节计）。
- **端到端时延**：`接收时刻 − 文本内嵌发送时刻`，输出 P50/P95/P99/最大值/均值/最小值。
- **错误**：负载期间收到的 `error` 帧总数（应为 0）。

退出码：`0` 表示缺失、重复、错误均为 0，否则 `2`。

## 可选真实 AI（默认关闭）

`functional.py --with-ai` 才发送 `ask`，且仅当服务端 `aiReady=true` 时执行：
校验 `question` 广播（kind/name/role/text）与随后 `ai` 广播（name==role）。

⚠️ 该选项会触发真实 DeepSeek 调用，**可能产生 API 费用**，默认与 `smoke.py`、`load.py`
均不触发。服务端缺密钥时 `aiReady=false`，测试自动跳过。

## 约定

- 只写 `tests/` 目录，不碰其它分工文件。
- 不做 Git 操作；构建与验收由集成方负责。
- 测试进程自身不启动服务、不读取密钥、不联网下载。
