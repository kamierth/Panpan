# RelayChat 轻聊

独立课程项目，只做高性能多人聊天和自定义 AI 角色。C++20 Linux Drogon + JsonCpp，无构建静态网页。默认 127.0.0.1:8090，浏览器同源 /ws，直接客户端可无 Origin，本地演示。无账号，房间与历史驻内存，服务重启清空。AI 角色由各浏览器本地管理，仅显式提问时发送给服务端，其他成员共享问题和答案，看不到角色指令。

WebSocket 每帧一个 JSON 对象，字段 type，时间 ts 为 Unix 毫秒。客户端首帧 {type:"join",room,name}，房间名和昵称 1–24 字符，同房昵称唯一。服务端单播 {type:"welcome",room,name,aiReady:boolean,users:string[],history:Message[]} 最近 100 条。加入和离开广播 {type:"users",users:string[]}。客户端 {type:"say",text} 或 {type:"ask",text,role,prompt}。text 1–2000 字符，role 1–24，prompt 1–1500。错误单播 {type:"error",message}。不做隐式上下文。

Message = {type:"message",id:string,name,text,ts:number,kind:"human"|"question"|"ai",role:string}。普通聊天 role 为空串。提问先广播 question，再由后台生成并广播最终 ai，AI 的 name 等于角色名。AI 失败广播 {type:"error",message}，缺密钥拒绝提问但聊天不受影响。禁止把 prompt、密钥发给其他客户端或写日志。前端纯文本安全渲染。

分工严格分离。每路只写自己的文件。无需 Git 提交。Codex 集成编译。

- server 仅写 server/main.cpp 和根 CMakeLists.txt。find_package(Drogon CONFIG REQUIRED)，链接 Drogon::Drogon 和 Threads，目标 relaychat 含 server/main.cpp 和 server/ai.cpp。Drogon WebSocketController，服务从当前目录的 web 提供静态站点。房间内有序，序列化一次广播，避免全局锁覆盖发送，保护并发和生命周期，限制帧大小，释放空房。调用下面的 AI 接口，回调安全处理房间生命周期。不要实现 ai.hpp。
- ai 仅写 server/ai.hpp 和 server/ai.cpp。全局 namespace ai 提供 bool ready(); bool submit(std::string prompt,std::string text,std::function<void(bool,std::string)> done); 后者非阻塞，拒绝返回 false 不回调，成功入队后后台回调一次，成功为 true 和回答，失败 false 和中文安全提示。最多两并发、有限队列。真实 DeepSeek Chat Completions，模型环境变量 DEEPSEEK_MODEL 默认 deepseek-flash。JsonCpp，WSL 有 curl 可执行程序，无 libcurl 头。posix_spawn 无 shell，密钥 DEEPSEEK_API_KEY 及正文经匿名管道传入，不落盘不放命令行，超时与输出限制，处理 SIGPIPE。无其他依赖。
- web 仅写 web/index.html、web/app.js、web/style.css，原生 HTML CSS JS 无外部资源。专业简洁中文聊天界面，深蓝绿配色，图标、头像、响应式。首屏输入昵称、房间，支持新标签页不同昵称。在线成员、聊天、明确 AI 等待提示。预置三个可编辑角色，支持新增编辑删除、本地持久化、普通聊天/指定一个角色提问切换。披露外发范围。聊天记录自动滚动，支持中文输入法。无假数据。
- bench 仅写 tests/ 下 Python 3.13 websockets 客户端及说明。真实 WebSocket 校验同房、隔离、历史、错误、可选真实 AI，另做可配置并发连接、速率、时长的广播负载测试，精确统计收发量、缺失、重复、吞吐、端到端 P50/P95/P99、最大值。一键小规模冒烟。不调用付费 API，不启动服务。
