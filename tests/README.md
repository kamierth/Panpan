# Panpan 桌面端协议验收

使用 Python 3.13 和 websockets 12–15。脚本会写入账号和消息，请使用独立测试库。

在项目根目录的 WSL 终端启动已构建的测试服务。

```bash
tmp=$(mktemp -d)
RELAY_DB="$tmp/chat.sqlite3" RELAY_KEYS=:memory: ~/relaychat-build/relaychat --test-server
```

在项目根目录的 PowerShell 终端执行以下命令。

```powershell
$env:RELAYCHAT_V2_URL="ws://127.0.0.1:8091/v2/ws"
$env:RELAY_TEST_URL=$env:RELAYCHAT_V2_URL
py -3.13 tests/v2functional.py --url $env:RELAYCHAT_V2_URL
py -3.13 tests/v3functional.py --url $env:RELAYCHAT_V2_URL
py -3.13 tests/v4functional.py
```

V2 覆盖账号与消息，V3 覆盖附件和群 AI，V4 覆盖配置、私聊 AI、会话管理和未读状态。V4 加 `--live` 会使用 DEEPSEEK_API_KEY 发起计费请求。
