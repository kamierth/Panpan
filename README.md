# RelayChat · 轻聊

轻聊是用 Qt Quick 编写的桌面聊天软件。你可以通过个人号码私聊，通过群号加入群聊，发送文字、图片与文件。群主可以为群聊添加带自定义头像和性格的 AI。成员输入 @ 选择 AI 提问，群内所有人都能看到回答。

## 本机启动

先按下文启动服务端，再打开 `build/desktop-v4/RelayChat.exe`。第一次使用请注册并记下个人号码。打开两个窗口分别登录不同账号即可互聊。只看界面可加参数 `--demo`，其中的账号和消息都是示例。旧版网页仍使用独立的访客房间，不能与桌面账号互聊。

### 重新构建桌面端

在项目根目录打开 PowerShell。也可以直接用 Qt Creator 打开 client/CMakeLists.txt 并选择 Qt 6.12.1 MinGW 64 位套件。

```powershell
$env:Path = "D:/Qt/Tools/mingw1510_64/bin;D:/Qt/Tools/Ninja;D:/Qt/Tools/CMake_64/bin;D:/Qt/6.12.1/mingw_64/bin;$env:Path"
cmake -S client -B build/qt -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH=D:/Qt/6.12.1/mingw_64
cmake --build build/qt --parallel 4
New-Item -ItemType Directory -Force build/desktop-v4 | Out-Null
Copy-Item build/qt/RelayChat.exe build/desktop-v4/
windeployqt --release --qmldir client --no-translations --no-opengl-sw --no-system-d3d-compiler build/desktop-v4/RelayChat.exe
```

### 启动服务端

在 Windows PowerShell 进入本项目目录，使用本机 WSL Ubuntu 和已安装的 Drogon 构建。需要 C++20、CMake、Drogon、JsonCpp、curl。本机的依赖位于 Ubuntu 主目录的 coderound-i1/prefix 和 coderound-i1/libs/usr，其他机器请配置 CMAKE_PREFIX_PATH。

```powershell
$env:WSLENV = (@($env:WSLENV,'DEEPSEEK_API_KEY/u','DEEPSEEK_MODEL/u') -ne '') -join ':'
wsl.exe -e bash run.sh
```

若 WSL 直连 DeepSeek 超时，且本机可信 HTTP 代理仍监听 127.0.0.1:7890，可把上面最后一行改为 `wsl.exe -e env https_proxy=http://127.0.0.1:7890 bash run.sh`。服务重启后，网页版访客房间会清空。

打开 [轻聊](http://127.0.0.1:8090/)。在两个浏览器窗口中输入相同房间和不同昵称。不配置密钥也能聊天。使用真实 AI 会产生 API 费用，默认模型 deepseek-flash。

## AI 私聊和模型设置

桌面端登录后，打开左下角设置 → AI 设置 → AI 调用接口设置，选择 DeepSeek、OpenAI、Gemini 或豆包（火山方舟），在服务商官网申请密钥并填入。模型 ID 可以自行修改，思考程度建议先用模型默认。默认 DeepSeek 选项继续读取服务端环境变量，原有群 AI 也沿用此方式。

点击左侧加号 → 创建 AI 私聊，或由群主在群聊资料添加 AI。选择已保存配置，填写角色设定。私聊直接发送文字，群聊输入 @。AI 每次只收到本次问题和角色设定，不读取历史和附件。调用费由配置所有者承担。创建者点开 AI 资料可更换头像。

服务端将密钥保存在 WSL 用户目录下独立的 .relaychat-keys.sqlite3 文件（0600，未加密）。请勿分享密钥库。只恢复聊天数据库时需重新填写密钥。服务端只连接四家服务商的固定官方地址。

## 试用流程

1. 左下角点头像设置昵称和照片。左侧搜索框可以筛选会话、按个人号码查人或按群号查群。右侧的加号用于建群。
2. 群主点聊天区右上角打开群聊资料，复制群号发给好友。好友搜索该号码，确认群名后加入。点群成员可以查看资料，点真人可发起私聊。
3. 群主点击「添加 AI」，选择头像，填写名字与性格，例如「小满，喜欢露营，回答简短自然」。输入 @ 后选小满，问「周末野餐带什么？」。提问时仅发送本次问题及角色指令给 DeepSeek，模型可能复述指令，请勿在角色说明里写秘密。
4. 点图片或文件按钮发送非空附件，单个最大 8 MiB。接收人可查看图片或另存为。只有对应私聊双方或群成员能读取附件。

## 数据与范围

本机演示采用回环连接。桌面账号、聊天记录、AI 和附件由服务端写入 SQLite，run.sh 默认使用 WSL 下的 ~/relaychat.sqlite3，可通过 RELAY_DB 指定路径。网页访客协议见 [PROTOCOL.md](PROTOCOL.md)，桌面协议见 [V2.md](V2.md) 和 [V3.md](V3.md)。

默认头像取自 [GitHub identicon](https://github.com/identicons/relaychat.png)。离线演示使用 [yyx990803](https://github.com/yyx990803)、[antfu](https://github.com/antfu)、[tj](https://github.com/tj)、[sindresorhus](https://github.com/sindresorhus)、[torvalds](https://github.com/torvalds)、[gaearon](https://github.com/gaearon) 的公开 GitHub 头像作为示例，演示姓名和消息均为虚构。

### 连接测试与头像

「测试连接」按当前表单发送一次简短请求，使用已保存的配置时可以留空密钥。测试可能计费，不会自动保存或写入聊天记录。豆包模型 ID 可替换为已开通的火山方舟模型或接入点 ID。

未上传自定义头像的 AI 使用服务商品牌图标。DeepSeek、OpenAI 和 Gemini 图标来自 [Lobe Icons](https://github.com/lobehub/lobe-icons)，豆包头像来自[豆包官网](https://www.doubao.com/chat/)。
