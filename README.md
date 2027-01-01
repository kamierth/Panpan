<img src="client/qml/assets/brand/icon.png" width="80" alt="Panpan">

# Panpan

Panpan 是一款支持自定义 AI 角色的桌面聊天软件。你可以用个人号码找到朋友，创建群聊，或让不同性格的 AI 加入对话。

[快速开始](#快速开始) · [账号与消息接口](docs/V2.md) · [AI 与附件接口](docs/V3.md) · [测试说明](tests/README.md)

| 场景 | 可以做什么 |
| --- | --- |
| 日常聊天 | 私聊、群聊、在线状态、未读提醒、引用、两分钟内撤回自己的消息 |
| 查找记录 | 全局或会话内搜索，按日期、发送人和消息类型筛选，定位前后文 |
| 图片与文件 | 粘贴截图或图片文件，预览确认后发送，聊天中自动显示缩略图 |
| 群管理 | 修改群名与头像、移出成员、退出或解散群聊，接收入群与退群等系统通知 |
| AI 对话 | 自定义角色、群内 @、视觉模型识图、流式 Markdown、代码块、LaTeX、停止与重新生成 |
| 连接恢复 | 断线自动重连，发送失败自动重试一次，仍失败可手动重试或放弃 |

## Windows 下载

[下载 Panpan v1.0.0（Windows x64）](https://github.com/kamierth/Panpan/releases/tag/v1.0.0)。解压整个目录，双击 `Demo.cmd` 即可体验离线示例。联机使用需要自建服务或由测试管理员提供配置。压缩包不含任何服务器凭据。

![Panpan 群聊界面，使用离线样例数据](docs/screens/chat.png)

| 群聊资料 | 深色模式与设置 |
| --- | --- |
| ![群聊资料](docs/screens/group.png) | ![深色设置](docs/screens/settings.png) |

## 性能实测

在 2 vCPU、1,612 MiB 内存的 Ubuntu 测试机上，隔离实例保持 1,000 条已认证的低活动 WSS 连接 30 秒后，逐条查询均成功，服务进程常驻内存为 64.3 MiB。连接使用同一账号，不代表 1,000 人同时发送消息。

| 同一路径下的公网复测 | 优化前 | v1.0.0 |
| --- | ---: | ---: |
| 私聊 P95 | 59.26 ms | 20.37 ms |
| 两人群聊 P95 | 58.76 ms | 20.61 ms |
| 1 MiB 文件上传与下载合计中位数 | 3.05 s | 2.09 s |

两轮均使用 WLAN 直连。历史读取和高负载尾延迟未稳定改善，详见[测试条件、原始数据及局限](docs/performance/README.md)。

## 项目结构

| 目录 | 内容 |
| --- | --- |
| [client](client/) | Windows 桌面端，使用 Qt 6、QML 和 Qt WebSockets |
| [server](server/) | Linux 服务端，使用 C++20、Drogon、SQLCipher 和 libcurl |
| [docs](docs/) | WebSocket 请求、响应、推送与恢复流程 |
| [tests](tests/README.md) | 功能测试与独立测试库使用说明 |

## 快速开始

仅体验界面时，构建客户端后运行 `build/desktop-v4/Panpan.exe --demo`。示例数据在本地展示，无需启动服务端或配置 API 密钥。

使用真实账号时，先启动服务端，再运行 `build/desktop-v4/Panpan.exe`。首次注册请记下个人号码。可以打开两个窗口分别登录不同账号，测试私聊和群聊。

### 构建桌面端（Windows）

以下示例使用 Qt 6.12.1 MinGW 64 位，需安装 Qt Quick、Quick Controls 和 WebSockets。请按安装位置调整路径，在项目根目录打开 PowerShell。也可以直接用 Qt Creator 打开 client/CMakeLists.txt 并选择 Qt 6.12.1 MinGW 64 位套件。

```powershell
$env:Path = "D:/Qt/Tools/mingw1510_64/bin;D:/Qt/Tools/Ninja;D:/Qt/Tools/CMake_64/bin;D:/Qt/6.12.1/mingw_64/bin;$env:Path"
cmake -S client -B build/qt -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH=D:/Qt/6.12.1/mingw_64
cmake --build build/qt --parallel 4
New-Item -ItemType Directory -Force build/desktop-v4 | Out-Null
Copy-Item build/qt/Panpan.exe build/desktop-v4/
windeployqt --release --qmldir client --no-translations --no-opengl-sw --no-system-d3d-compiler build/desktop-v4/Panpan.exe
```

### 启动服务端

在 Ubuntu 或 WSL Ubuntu 中准备 C++20、CMake、启用 OpenSSL 的 Drogon/Trantor、JsonCpp、SQLCipher 4 开发包、libsodium、Python 3.10+、OpenSSL 和 libcurl 7.85+ 开发包（Ubuntu 下为 `libcurl4-openssl-dev`）。依赖在自定义目录时设置 `CMAKE_PREFIX_PATH`。

首次使用先停服并备份原库。在项目根目录执行一次初始化。脚本自动导入旧版 `~/relaychat.sqlite3` 和 `~/.relaychat-keys.sqlite3`，缺少源文件时会创建空库。自定义路径请先核对并用 RELAY_DB 和 RELAY_KEYS 指定源库。初始化拒绝覆盖已有安装。

```bash
# Ubuntu x86_64，使用 libsqlcipher-dev 提供的库
LD_PRELOAD=/usr/lib/x86_64-linux-gnu/libsqlcipher.so python3 secure_setup.py
cp ~/.config/panpan/panpan-ca.crt build/desktop-v4/
```

Windows PowerShell 下运行 `.\start-panpan.ps1`，会将 Windows 中的 DeepSeek 环境变量传给本次 WSL 服务。若已在 Linux 内配置环境变量，可运行 `bash run.sh`，默认在 `~/panpan-build` 构建。客户端使用 `wss://127.0.0.1:8090/v2/ws`。客户端目录只需要 CA 公共证书，请勿复制私钥。服务证书有效期一年，到期前需更新证书和客户端信任文件。普通聊天无需模型密钥。默认 DeepSeek 可设置环境变量 `DEEPSEEK_API_KEY` 和 `DEEPSEEK_MODEL`。

### 可选的云端测试连接

默认启动连接本机。运行 `Panpan.exe --cloud` 时，客户端从 Windows 的 `%LOCALAPPDATA%\PanpanCloud` 读取三个独立文件，窗口标题显示“云端测试”。两套服务的账号、消息和模型配置互相独立。

| 文件 | 内容 |
| --- | --- |
| endpoint | 一行 WSS 地址，包含路径 `/v2/ws` |
| panpan-ca.crt | 签发云端证书的 CA 公共证书，服务证书须匹配地址 |
| access | 测试入口凭据，64 位小写十六进制字符串。仅分发给授权测试人员 |

在 Windows 上，云端 IPv4 连接优先使用有默认路由的物理网卡。客户端内部一次性回环连接仅中转此目标的加密流量，使用 `IP_UNICAST_IF` 选择出口，不修改系统路由或其他应用的代理。找不到可用物理网卡或配置为域名时沿用系统路由。普通启动仍连接本机。

云端入口应在反向代理校验 `X-Panpan-Access`，移除此请求头后转发至本机服务。此凭据不代替账号登录。请勿把凭据、服务端私钥或模型密钥打包进客户端或提交仓库。

### 数据安全与备份

正式服务使用 SQLCipher 加密 `~/.local/share/panpan/chat.db` 和 `api.db`，两库密钥分别位于 `~/.config/panpan/chat.key` 和 `api.key`。请停服备份整个数据目录，另行安全保管密钥。丢失密钥无法解密。迁移不会删除原明文库，需妥善保管旧副本。服务端在运行时可解密数据，拥有服务账号权限的人也可读取密钥。测试模式仅供隔离数据使用，使用明文 WS 和临时测试库。

## AI 私聊和模型设置

桌面端登录后，打开左下角设置 → AI 设置 → AI 调用接口设置，选择 DeepSeek、OpenAI、Gemini 或豆包（火山方舟），在服务商官网申请密钥并填入。模型 ID 可以自行修改，思考程度建议先用模型默认。选择「服务端默认」的角色读取服务进程的 DeepSeek 环境变量。绑定已保存配置的角色使用该配置。

点击左侧加号 → 创建 AI 私聊，或由群主在群聊资料添加 AI。选择已保存配置，按需填写角色设定。私聊直接发送文字，群聊输入 @。提问内容、角色设定、相关上下文和用于识图的图片可能会发送至所选服务商，请避免提交敏感信息。调用费由配置所有者承担。创建者点开 AI 资料可修改名字和头像，群内编号保持不变。

自定义服务商支持 OpenAI Chat Completions 兼容接口，填写配置名称、HTTPS Base URL、模型 ID 和密钥。仅支持可直连的公网 IPv4 域名和默认 443 端口。更改地址需要重填密钥。火山方舟预设豆包、Kimi 和 GLM，也可手填模型或接入点 ID。

## 试用流程

1. 左下角点头像设置昵称和照片。左侧搜索框可以筛选会话、按个人号码查人或按群号查群。右侧的加号用于建群。
2. 群主点聊天区右上角打开群聊资料，复制群号发给好友。好友搜索该号码，确认群名后加入。点群成员可以查看资料，点真人可发起私聊。
3. 群主点击「添加 AI」，选择头像，填写名字与性格，例如「小满，喜欢露营，回答简短自然」。输入 @ 后选小满，问「周末野餐带什么？」。模型可能复述指令，请勿在角色说明里写秘密。
4. 点图片或文件按钮发送非空附件，单个最大 8 MiB。接收人可查看图片或另存为。只有对应私聊双方或群成员能读取附件。
5. 按 `Ctrl+F` 搜索当前会话，点击结果查看上下文。右键消息可引用，满足撤回条件时也可撤回。
6. 在输入框按 `Ctrl+V` 粘贴截图或复制的单张图片，确认预览后发送。点击聊天中的缩略图查看原图。
7. 群资料中的「退出群聊」「解散群聊」和移出成员均需二次确认。隐藏会话会保留成员身份。被移出或群聊解散时，离线账号会在下次登录后收到未确认的提示。

## 运行与排查

| 现象 | 检查项 |
| --- | --- |
| 客户端无法连接 | 确认服务已监听 8090，客户端旁的 `panpan-ca.crt` 来自当前安装。8091 仅供隔离测试 |
| 只有默认 AI 不回复 | 检查启动服务的进程能否读取 `DEEPSEEK_API_KEY`。Windows 设置变量后重新打开 PowerShell，再运行 `.\start-panpan.ps1` |
| 自定义模型不回复 | 在 AI 设置中测试连接，检查服务地址、模型权限和余额。自定义地址需要可直连 |
| WSL 内置模型无法访问外网 | 检查 WSL 到服务商的 HTTPS 连接。可在 `~/.config/panpan/https_proxy` 填写 WSL 可访问的代理地址，重启服务后生效 |
| 网络中断 | 保持窗口打开。客户端使用有效期 24 小时的临时令牌恢复会话，关闭窗口会丢弃令牌和待重试消息 |

## 数据与范围

本机演示采用回环连接。桌面账号、聊天记录、AI 和附件由服务端写入加密数据库。客户端与服务端通过 WSS 通信，服务端可读取消息内容。桌面协议见 [V2.md](docs/V2.md) 和 [V3.md](docs/V3.md)，两篇共用 `/v2/ws`。

应用图标和坐姿熊猫吉祥物原图位于 client/qml/assets/brand，真人默认头像使用吉祥物。离线演示使用 [yyx990803](https://github.com/yyx990803)、[antfu](https://github.com/antfu)、[tj](https://github.com/tj)、[sindresorhus](https://github.com/sindresorhus)、[torvalds](https://github.com/torvalds)、[gaearon](https://github.com/gaearon) 的公开 GitHub 头像作为示例，演示姓名和消息均为虚构。

### 连接测试与头像

「测试连接」按当前表单发送一次简短请求，使用已保存的配置时可以留空密钥。测试可能计费，不会自动保存或写入聊天记录。豆包模型 ID 可替换为已开通的火山方舟模型或接入点 ID。

未上传自定义头像的 AI 使用服务商品牌图标。DeepSeek、OpenAI 和 Gemini 图标来自 [Lobe Icons](https://github.com/lobehub/lobe-icons)，豆包头像来自[豆包官网](https://www.doubao.com/chat/)。
