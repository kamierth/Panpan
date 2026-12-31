# Panpan 桌面端协议验收

使用 Python 3.13 和 websockets 12–15。脚本会写入账号和消息，请使用独立测试库。

在项目根目录的 WSL 终端启动已构建的测试服务。

```bash
tmp=$(mktemp -d)
RELAY_DB="$tmp/chat.sqlite3" RELAY_KEYS=:memory: ~/panpan-build/relaychat --test-server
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

## 近期功能回归

继续使用上述隔离服务，在仓库根目录执行。V8 和 V10 固定连接本机 8091。

```powershell
py -3.13 tests/v8search.py
py -3.13 tests/v10recovery.py
```

- V5–V7 覆盖 AI 记忆、群资料与系统通知、流式与视觉能力校验。可分别查看 [V5](v5memory.py)、[V6](v6group_meta.py)、[V7](v7stream_vision.py) 的入口与可选参数。
- [V8](v8search.py) 验证搜索、定位、权限和撤回。[V10](v10recovery.py) 验证会话恢复、消息去重、附件重试、群管理与离线通知确认。
- [V9](v9generation.py) 依赖能按约定分段返回文本的模拟模型服务，不能直接用正式模型替代。不要在带真实密钥的普通测试进程上运行。

Qt 测试使用模拟传输层。将 Qt 和 MinGW 的 bin 目录加入 PATH 后，在项目根目录运行 `qmltestrunner.exe -input tests -platform offscreen`，覆盖 Markdown、会话切换、断线恢复、失败重试和通知队列。
