# RelayChat · 轻聊

一个供课程演示的多人聊天室。不同用户可以在同一个房间里使用自己的 AI 角色。所有人都能看到提问和回答，其他成员看不到创建者的角色配置界面。提问时模型可能复述指令，请勿在角色说明里填写秘密。

## 本机启动

当前 Windows 桌面端位于 `build/desktop/RelayChat.exe`，需要同时运行服务端。桌面端通过 QSettings 在本机保存角色，与浏览器的角色设置相互独立。两个客户端输入相同房间、不同昵称即可互聊。客户端默认连接本机，暂不支持跨电脑连接。

### 重新构建桌面端

在项目根目录打开 PowerShell。也可以直接用 Qt Creator 打开 client/CMakeLists.txt 并选择 Qt 6.12.1 MinGW 64 位套件。

```powershell
$env:Path = "D:/Qt/Tools/mingw1510_64/bin;D:/Qt/Tools/Ninja;D:/Qt/Tools/CMake_64/bin;D:/Qt/6.12.1/mingw_64/bin;$env:Path"
cmake -S client -B build/qt -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH=D:/Qt/6.12.1/mingw_64
cmake --build build/qt --parallel 4
New-Item -ItemType Directory -Force build/desktop | Out-Null
Copy-Item build/qt/RelayChat.exe build/desktop/
windeployqt --release --qmldir client --no-translations --no-opengl-sw --no-system-d3d-compiler build/desktop/RelayChat.exe
```

### 启动服务端

在 Windows PowerShell 进入本项目目录，使用本机 WSL Ubuntu 和已安装的 Drogon 构建。需要 C++20、CMake、Drogon、JsonCpp、curl。本机的依赖位于 Ubuntu 主目录的 coderound-i1/prefix 和 coderound-i1/libs/usr，其他机器请配置 CMAKE_PREFIX_PATH。

```powershell
$env:WSLENV = (@($env:WSLENV,'DEEPSEEK_API_KEY/u','DEEPSEEK_MODEL/u') -ne '') -join ':'
wsl.exe -e bash run.sh
```

若 WSL 直连 DeepSeek 超时，且本机可信 HTTP 代理仍监听 127.0.0.1:7890，可把上面最后一行改为 `wsl.exe -e env https_proxy=http://127.0.0.1:7890 bash run.sh`。服务重启将清空内存房间。

打开 [轻聊](http://127.0.0.1:8090/)。在两个浏览器窗口中输入相同房间和不同昵称。不配置密钥也能聊天。使用真实 AI 会产生 API 费用，默认模型 deepseek-flash。

## 答辩演示

1. 两个窗口进入同一房间，展示在线成员和消息广播。第三个窗口进入另一房间验证消息隔离。
2. 新建一个角色「答辩考官」，指令写「只问一个关于本题性能指标的追问，不直接给答案」。选中它，发送「我用 WebSocket 实现了聊天广播」。
3. 等待 AI 回答期间，另一个窗口继续普通聊天，观察消息是否及时到达。对比 AI 响应耗时和聊天室转发延迟。
4. 改动角色指令后再提问，展示回复差异。回到普通聊天模式，说明发送给模型的范围。

## 边界

本机演示版，昵称不是身份认证。消息和房间存于内存，不能用作长期存档。角色保存在当前浏览器的本地存储。普通消息只在聊天室分发。主动向 AI 提问会发送该条问题及角色指令，不自动附带房间历史。详见[消息协议](PROTOCOL.md)。
