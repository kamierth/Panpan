# RelayChat V2 账号聊天传输层（Qt 6.12）

`V2Transport` 是对 V2.md 中 `/v2/ws` 账号协议的纯传输封装：QWebSocket 连接、请求/响应关联、类型化信号、错误上报与消息去重。**不接入现有 `/ws` UI、不修改 CMake、不保存密码、不落盘会话状态。**

## 文件与接入

| 文件 | 说明 |
| --- | --- |
| `v2transport.h` | 值类型 `relay::V2User/V2Group/V2Message`（Q_GADGET）+ `relay::V2Transport`（Q_OBJECT） |
| `v2transport.cpp` | 实现 |
| `README.md` | 本文档 |

CMake 接入（由集成方完成；本仓库现有 `client/CMakeLists.txt` 未改动）：

```cmake
target_sources(<target> PRIVATE
    transport/v2transport.h      # 需进 HEADERS 列表，moc 处理 Q_GADGET 与 Q_OBJECT
    transport/v2transport.cpp
)
```

依赖：`Core` + `Network`（`WebSockets` 组件，与现有 `QWebSocket` 一致）。无需 JsonCpp（客户端用 Qt 的 `QJson*`）。

## 快速上手

```cpp
#include "transport/v2transport.h"

auto *t = new relay::V2Transport(this);
t->setUrl(QStringLiteral("ws://127.0.0.1:8090/v2/ws"));

connect(t, &relay::V2Transport::connected, this, [t] {
    t->registerAccount(u"张三"_qs, u"password123"_qs, u"user_01"_qs); // 注册并自动登录
});
connect(t, &relay::V2Transport::loggedIn, this, [t](relay::V2User me) {
    t->requestList();
    t->fetchHistory(QStringLiteral("group"), QStringLiteral("200001"));
});
connect(t, &relay::V2Transport::messageReceived, this,
        [](relay::V2Message m) { /* 渲染到会话列表，按 m.mid 唯一 */ });
connect(t, &relay::V2Transport::requestFailed, this,
        [](QString id, QString op, QString msg) { /* msg 为中文，可直接显示 */ });

t->connectToServer();
```

## 属性

| 属性 | 类型 | 说明 |
| --- | --- | --- |
| `url` | `QString` | 服务地址，默认 `ws://127.0.0.1:8090/v2/ws`，连接前设置 |
| `connected` | `bool` | WebSocket 已建立（不代表已登录） |
| `connecting` | `bool` | 连接建立中 |
| `uid` | `QString` | 当前登录账号（`register`/`login` 成功后设置；断开清空） |
| `me` | `V2User` | 当前用户 `{uid,name,avatar}` |
| `error` | `QString` | 最近一次错误（本地校验或服务端 `message`），中文 |

## 操作 -> 成功信号 / 失败

每个操作返回 `bool`：`false` 表示**本地校验未通过**（只设置 `error`，不发帧）；`true` 表示已发出，结果通过信号回传。服务端 `{type:"error"}` 统一走 `requestFailed(id, op, message)`，并同步写 `error`。

| 方法 | 参数（本地校验） | 成功信号 |
| --- | --- | --- |
| `registerAccount(name, password, avatar)` | name 1–24 字；password 8–128 字节；avatar=`user_01..06` | `registered(V2User)`（同时置 `uid`/`me`） |
| `login(uid, password)` | uid 非空；password 8–128 字节 | `loggedIn(V2User)`（同时置 `uid`/`me`） |
| `updateProfile(name, avatar)` | 同上 name/avatar | `profileUpdated(V2User)`（更新 `me`） |
| `queryUser(uid)` | uid 非空 | `userFetched(V2User)` |
| `createGroup(name)` | name 1–24 字 | `groupCreated(V2Group)` |
| `joinGroup(gid)` | gid 非空 | `groupJoined(V2Group)` |
| `queryGroup(gid)` | gid 非空 | `groupFetched(V2Group, members)`，`members` 为 `V2User` map 列表 |
| `requestList()` | — | `listed(groups, peers)`，`groups`/`peers` 为 `V2Group`/`V2User` map 列表 |
| `sendMessage(kind, target, text)` | kind=`dm`/`group`；target 非空；text 1–2000 字 | `messageSent(V2Message)` |
| `fetchHistory(kind, target, before="")` | 同上 kind/target；`before` 排他 mid，空则最近 50 条正序 | `historyFetched(kind, target, messages)`，`messages` 为 `V2Message` map 列表 |
| `logout()` / `disconnectFromServer()` | — | 断开并清空状态，无错误 |

**登出即断开**：`logout()` 等价 `disconnectFromServer()`，`m_manualClose` 保证不误报「连接已断开」。

## 推送与消息去重

- 服务端 `{type:"message",message}` → `messageReceived(V2Message)`，含发件人字段。
- **按 `mid` 全局去重**：`m_seenMids` 有界集合（容量 512，FIFO 淘汰）。对同一 `mid` 只发出**一次**实时信号：
  - 若 `send` 成功回包先到 → `messageSent` 记录该 `mid`，随后的回声推送被丢弃；
  - 若回声推送先到 → `messageReceived` 记录该 `mid`，随后 `send` 回包不再重复发 `messageSent`。
  - 结论：同一条消息 UI 至多收到一次（要么 `messageSent` 要么 `messageReceived`），自身发送与回声不会重复渲染。
- `fetchHistory` 返回的 `mid` 不写入去重集合，不影响历史分页；历史与实时流由 UI 各自归并。

## 断线清理

`onDisconnected` 触发时一律 `clearSessionState()`：清空 `uid`/`me`、未决请求 `m_pending`、去重集合 `m_seenMids`。意外断线（非 `logout`）额外设置 `error="连接已断开"` 并发出 `connectedChanged`/`uidChanged`/`meChanged` 通知。

## 安全与边界

- **不保存密码**：`password` 仅在请求帧构造时使用，不进入成员变量、不写 `QSettings`。
- 不回退到原 `/ws` 协议；本层只实现 V2.md 的真人聊天操作（无 AI 能力）。
- 协议里 `from` 由服务端填写，客户端从不伪造发件人（`sendMessage` 仅发送 kind/target/text）。

## 风险提示（供集成方）

1. **moc 必须处理 `v2transport.h`**：头文件内含 `Q_GADGET`（3 个值类型）与 `Q_OBJECT`（传输类），须列入 CMake `HEADERS`，否则链接期 `staticMetaObject` 未定义。
2. **跨线程使用时注册元类型**：构造函数已 `qRegisterMetaType<V2User/V2Group/V2Message>()`；若需在 QML 中作为未创建类型暴露，另用 `qmlRegisterUncreatableType<relay::V2User>(...)`。
3. `before` 传空串表示不分页（最近 50 条），历史翻页请把最后一条消息的 `mid` 作为 `before` 传入。
4. 密码长度按 UTF-8 字节（8–128）校验，与服务端一致；名称/文本长度按 `QString::size()`（UTF-16 码元）校验，BMP 内中文/英文均为 1。
