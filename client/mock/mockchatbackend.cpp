#include "mockchatbackend.h"
#include "previewmessagemodel.h"

#include <QGuiApplication>
#include <QClipboard>
#include <QDateTime>
#include <QVariantMap>

MockChatBackend::MockChatBackend(QObject *parent)
    : QObject(parent)
    , m_messages(new PreviewMessageModel(this))
{
    m_aiTimer.setSingleShot(true);
    m_connectTimer.setSingleShot(true);

    loadDefaultRoles();
    updateRecentRooms(m_currentRoom);
    rebuildOnlineUsers();
    populateRoomData(m_currentRoom);
}

QAbstractItemModel *MockChatBackend::messages() const
{
    return m_messages;
}

void MockChatBackend::loadDefaultRoles()
{
    m_roles.clear();

    auto makeRole = [](const QString &id, const QString &name, const QString &avatar,
                       const QString &color, const QString &prompt) {
        QVariantMap m;
        m.insert(QStringLiteral("id"), id);
        m.insert(QStringLiteral("name"), name);
        m.insert(QStringLiteral("avatar"), avatar);
        m.insert(QStringLiteral("color"), color);
        m.insert(QStringLiteral("prompt"), prompt);
        return m;
    };

    m_roles.append(makeRole(
        QStringLiteral("role_cr"),
        QStringLiteral("代码审阅"),
        QStringLiteral("CR"),
        QStringLiteral("#2B5F82"),
        QStringLiteral("你是资深 C++20 与网络并发工程师。审阅代码时只指出生命周期、锁粒度与异常安全隐患，优先给出精简可编译代码，不讲客套话。")
    ));
    m_roles.append(makeRole(
        QStringLiteral("role_examiner"),
        QStringLiteral("答辩考官"),
        QStringLiteral("考"),
        QStringLiteral("#3D6B58"),
        QStringLiteral("你担任软件工程课程答辩评委。针对陈述只追问一个关于吞吐指标、端到端延迟或异常边界的关键问题，不直接给答案。")
    ));
    m_roles.append(makeRole(
        QStringLiteral("role_trans"),
        QStringLiteral("中英互译"),
        QStringLiteral("译"),
        QStringLiteral("#64577A"),
        QStringLiteral("你是技术文档翻译助手：中文译为地道英文，英文译为准确中文，只输出译文正文，保留专有名词与代码标识符。")
    ));
    m_roles.append(makeRole(
        QStringLiteral("role_arch"),
        QStringLiteral("架构顾问"),
        QStringLiteral("架"),
        QStringLiteral("#7A5E42"),
        QStringLiteral("聚焦分布式与桌面软件分层解耦，分析方案权衡点，控制在三点以内。")
    ));
}

void MockChatBackend::rebuildOnlineUsers()
{
    m_onlineUsers.clear();
    const QString selfAvatar = m_userName.isEmpty() ? QStringLiteral("我") : m_userName.left(1).toUpper();

    auto makeUser = [](const QString &name, const QString &avatar, const QString &color, bool self) {
        QVariantMap u;
        u.insert(QStringLiteral("name"), name);
        u.insert(QStringLiteral("avatar"), avatar);
        u.insert(QStringLiteral("color"), color);
        u.insert(QStringLiteral("isSelf"), self);
        return u;
    };

    m_onlineUsers.append(makeUser(m_userName, selfAvatar, QStringLiteral("#2B5F82"), true));

    if (m_currentRoom == QLatin1String("fresh-room")) {
        // Minimal presence in empty room
        emit onlineUsersChanged();
        return;
    }

    m_onlineUsers.append(makeUser(QStringLiteral("林知夏"), QStringLiteral("林"), QStringLiteral("#4E6E58"), false));
    m_onlineUsers.append(makeUser(QStringLiteral("陈默"),   QStringLiteral("陈"), QStringLiteral("#7A5C61"), false));
    if (m_currentRoom == QLatin1String("cpp-backend")) {
        m_onlineUsers.append(makeUser(QStringLiteral("苏航"),   QStringLiteral("苏"), QStringLiteral("#5B6478"), false));
        m_onlineUsers.append(makeUser(QStringLiteral("许嘉言"), QStringLiteral("许"), QStringLiteral("#826A4B"), false));
    }
    emit onlineUsersChanged();
}

void MockChatBackend::updateRecentRooms(const QString &activeRoom)
{
    struct RoomSeed {
        QString name;
        int count;
        QString topic;
    };

    QVector<RoomSeed> seeds = {
        {QStringLiteral("cpp-backend"),       5, QStringLiteral("Drogon WebSocket 广播与并发架构讨论")},
        {QStringLiteral("defense-rehearsal"), 3, QStringLiteral("软件工程课程答辩演练与性能追问")},
        {QStringLiteral("qt-ui-design"),      3, QStringLiteral("桌面客户端视觉规范与交互评审")},
        {QStringLiteral("fresh-room"),        1, QStringLiteral("新建空白房间")}
    };

    bool found = false;
    for (const auto &s : seeds) {
        if (s.name == activeRoom) {
            found = true;
            break;
        }
    }
    if (!found && !activeRoom.isEmpty()) {
        seeds.prepend({activeRoom, 1, QStringLiteral("临时内存会话房间")});
    }

    m_recentRooms.clear();
    for (const auto &s : seeds) {
        QVariantMap item;
        item.insert(QStringLiteral("name"), s.name);
        item.insert(QStringLiteral("onlineCount"), s.count);
        item.insert(QStringLiteral("topic"), s.topic);
        item.insert(QStringLiteral("active"), s.name == activeRoom);
        if (s.name == activeRoom)
            m_roomTopic = s.topic;
        m_recentRooms.append(item);
    }
    emit recentRoomsChanged();
}

void MockChatBackend::populateRoomData(const QString &roomName)
{
    QVector<PreviewMessageModel::Entry> list;

    auto add = [&](const QString &sender, const QString &avatar, const QString &color,
                   const QString &kind, const QString &targetRole, const QString &time,
                   qint64 mins, bool isOwn, const QString &text) {
        PreviewMessageModel::Entry e;
        e.id = QStringLiteral("m_%1").arg(++m_nextId);
        e.senderName = sender;
        e.senderAvatar = avatar;
        e.senderColor = color;
        e.kind = kind;
        e.targetRole = targetRole;
        e.timestamp = time;
        e.rawText = text;
        e.segments = (kind == QLatin1String("system") || kind == QLatin1String("time"))
                     ? QVariantList()
                     : PreviewMessageModel::parseSegments(text);
        e.isOwn = isOwn;
        e.epochMinutes = mins;
        list.append(e);
    };

    const QString selfAvatar = m_userName.isEmpty() ? QStringLiteral("我") : m_userName.left(1).toUpper();

    if (roomName == QLatin1String("fresh-room")) {
        m_messages->setEntries(list);
        return;
    }

    if (roomName == QLatin1String("defense-rehearsal")) {
        add(QString(), QString(), QString(), QStringLiteral("time"), QString(),
            QStringLiteral("今天 14:40"), 880, false, QStringLiteral("今天 14:40"));
        add(QString(), QString(), QString(), QStringLiteral("system"), QString(),
            QStringLiteral("14:40"), 880, false, QStringLiteral("林知夏、陈默 已在房间内"));
        add(m_userName, selfAvatar, QStringLiteral("#2B5F82"), QStringLiteral("question"),
            QStringLiteral("答辩考官"), QStringLiteral("14:41"), 881, true,
            QStringLiteral("我使用 Drogon 实现了单房间序列化的 WebSocket 聊天广播，并在独立线程池处理 DeepSeek 请求。"));
        add(QStringLiteral("答辩考官"), QStringLiteral("考"), QStringLiteral("#3D6B58"),
            QStringLiteral("ai"), QString(), QStringLiteral("14:41"), 881, false,
            QStringLiteral("当某个房间内有 50 个并发客户端，其中 1 个客户端处于弱网接收缓冲区满（TCP 零窗口）状态时，你的广播实现是否会拖慢同一房间内其余 49 个正常客户端的端到端 P99 延迟？请给出实测数据依据。"));
        add(QStringLiteral("陈默"), QStringLiteral("陈"), QStringLiteral("#7A5C61"),
            QStringLiteral("human"), QString(), QStringLiteral("14:42"), 882, false,
            QStringLiteral("这个问题问到点子上了，正好可以用 tests/ 下的负载脚本现场跑一组 P50/P99 对比。"));
        m_messages->setEntries(list);
        return;
    }

    // Default rich technical room (#cpp-backend or any custom room)
    add(QString(), QString(), QString(), QStringLiteral("time"), QString(),
        QStringLiteral("今天 15:18"), 918, false, QStringLiteral("今天 15:18"));
    add(QString(), QString(), QString(), QStringLiteral("system"), QString(),
        QStringLiteral("15:18"), 918, false, QStringLiteral("许嘉言 加入了房间"));

    add(QStringLiteral("陈默"), QStringLiteral("陈"), QStringLiteral("#7A5C61"),
        QStringLiteral("human"), QString(), QStringLiteral("15:19"), 919, false,
        QStringLiteral("最后一个客户端退房销毁房间时，后台 AI 异步回调不能直接持有房间裸指针。"));

    // Own consecutive messages + @AI invocation
    add(m_userName, selfAvatar, QStringLiteral("#2B5F82"),
        QStringLiteral("human"), QString(), QStringLiteral("15:19"), 919, true,
        QStringLiteral("收到，房间生命周期已改为 weak_ptr 守护。"));
    add(m_userName, selfAvatar, QStringLiteral("#2B5F82"),
        QStringLiteral("question"), QStringLiteral("代码审阅"), QStringLiteral("15:20"), 920, true,
        QStringLiteral("如果先在房间互斥锁内拷贝连接列表副本，释放锁后再遍历发送广播，这种写法在 Drogon 里安全吗？"));

    // AI structured response with C++20 code block & concise explanation
    add(QStringLiteral("代码审阅"), QStringLiteral("CR"), QStringLiteral("#2B5F82"),
        QStringLiteral("ai"), QString(), QStringLiteral("15:20"), 920, false,
        QStringLiteral("安全且推荐。`WebSocketConnectionPtr` 为线程安全智能指针，锁内拷贝可将临界区缩短至微秒级：\n```C++20 · broadcast_guard.hpp\nstd::vector<drogon::WebSocketConnectionPtr> targets;\n{\n    std::scoped_lock lk(room->mtx);\n    targets.assign(room->peers.begin(), room->peers.end());\n}\nfor (const auto &conn : targets)\n    if (conn && conn->connected()) conn->send(payload);\n```"));

    // Consecutive messages from Lin Zhixia right in initial viewport (demonstrates 6px/2px grouped corner locking!)
    add(QStringLiteral("林知夏"), QStringLiteral("林"), QStringLiteral("#4E6E58"),
        QStringLiteral("human"), QString(), QStringLiteral("15:22"), 922, false,
        QStringLiteral("刚用负载脚本实测了 50 并发每秒 400 条广播帧，端到端 P99 延迟稳定在 2.4ms。"));
    add(QStringLiteral("林知夏"), QStringLiteral("林"), QStringLiteral("#4E6E58"),
        QStringLiteral("human"), QString(), QStringLiteral("15:22"), 922, false,
        QStringLiteral("即使有人正在等待 AI 生成回复，房间内的普通消息广播依然保持亚毫秒级转发。"));

    m_messages->setEntries(list);
}

bool MockChatBackend::joinRoom(const QString &name, const QString &room)
{
    const QString n = name.trimmed();
    const QString r = room.trimmed();

    if (n.isEmpty() || n.size() > 24) {
        m_errorMessage = QStringLiteral("昵称长度需为 1–24 个字符");
        emit errorMessageChanged();
        return false;
    }
    if (r.isEmpty() || r.size() > 24) {
        m_errorMessage = QStringLiteral("房间名称长度需为 1–24 个字符");
        emit errorMessageChanged();
        return false;
    }

    m_aiTimer.stop();
    if (m_aiThinking) {
        m_aiThinking = false;
        m_aiThinkingRole.clear();
        emit aiThinkingChanged();
    }

    if (!m_errorMessage.isEmpty()) {
        m_errorMessage.clear();
        emit errorMessageChanged();
    }

    if (m_userName != n) {
        m_userName = n;
        emit userNameChanged();
    }
    if (m_currentRoom != r) {
        m_currentRoom = r;
        updateRecentRooms(r);
        emit currentRoomChanged();
    } else {
        updateRecentRooms(r);
    }

    rebuildOnlineUsers();
    populateRoomData(r);

    if (m_connectionState != QLatin1String("connected")) {
        m_connectionState = QStringLiteral("connected");
        emit connectionStateChanged();
    }
    if (!m_inRoom) {
        m_inRoom = true;
        emit inRoomChanged();
    }
    return true;
}

void MockChatBackend::leaveRoom()
{
    m_aiTimer.stop();
    if (m_aiThinking) {
        m_aiThinking = false;
        m_aiThinkingRole.clear();
        emit aiThinkingChanged();
    }
    if (!m_errorMessage.isEmpty()) {
        m_errorMessage.clear();
        emit errorMessageChanged();
    }
    if (m_inRoom) {
        m_inRoom = false;
        emit inRoomChanged();
    }
}

void MockChatBackend::reconnect()
{
    if (m_connectionState == QLatin1String("connecting"))
        return;

    m_connectionState = QStringLiteral("connecting");
    emit connectionStateChanged();

    m_connectTimer.disconnect();
    connect(&m_connectTimer, &QTimer::timeout, this, [this]() {
        m_connectionState = QStringLiteral("connected");
        emit connectionStateChanged();
    });
    m_connectTimer.start(550);
}

QVariantMap MockChatBackend::findRoleById(const QString &roleId) const
{
    for (const QVariant &v : m_roles) {
        const QVariantMap m = v.toMap();
        if (m.value(QStringLiteral("id")).toString() == roleId)
            return m;
    }
    return QVariantMap();
}

bool MockChatBackend::sendMessage(const QString &text, const QString &roleId)
{
    if (m_connectionState != QLatin1String("connected")) {
        m_errorMessage = QStringLiteral("当前未连接服务端，请重连后再发送消息");
        emit errorMessageChanged();
        return false;
    }

    const QString trimmed = text.trimmed();
    if (trimmed.isEmpty())
        return false;
    if (trimmed.size() > 2000) {
        m_errorMessage = QStringLiteral("单条消息长度不能超过 2000 个字符");
        emit errorMessageChanged();
        return false;
    }

    QVariantMap targetRole;
    if (!roleId.isEmpty()) {
        targetRole = findRoleById(roleId);
        if (targetRole.isEmpty()) {
            m_errorMessage = QStringLiteral("所选 AI 角色不存在或已被删除");
            emit errorMessageChanged();
            return false;
        }
        if (!m_aiReady) {
            m_errorMessage = QStringLiteral("AI 服务当前未就绪，请先发送普通聊天消息");
            emit errorMessageChanged();
            return false;
        }
    }

    if (!m_errorMessage.isEmpty()) {
        m_errorMessage.clear();
        emit errorMessageChanged();
    }

    const QDateTime now = QDateTime::currentDateTime();
    const QString timeStr = now.toString(QStringLiteral("HH:mm"));
    const qint64 mins = now.time().hour() * 60 + now.time().minute();
    const QString selfAvatar = m_userName.isEmpty() ? QStringLiteral("我") : m_userName.left(1).toUpper();
    const QString roleName = targetRole.value(QStringLiteral("name")).toString();

    PreviewMessageModel::Entry entry;
    entry.id = QStringLiteral("m_%1").arg(++m_nextId);
    entry.senderName = m_userName;
    entry.senderAvatar = selfAvatar;
    entry.senderColor = QStringLiteral("#2B5F82");
    entry.kind = roleName.isEmpty() ? QStringLiteral("human") : QStringLiteral("question");
    entry.targetRole = roleName;
    entry.timestamp = timeStr;
    entry.rawText = trimmed;
    entry.segments = PreviewMessageModel::parseSegments(trimmed);
    entry.isOwn = true;
    entry.epochMinutes = mins;
    m_messages->appendEntry(entry);

    // Simulate asynchronous non-blocking AI response when @Role is invoked
    if (!roleName.isEmpty()) {
        m_aiThinking = true;
        m_aiThinkingRole = roleName;
        emit aiThinkingChanged();

        const QString roleAvatar = targetRole.value(QStringLiteral("avatar")).toString();
        const QString roleColor = targetRole.value(QStringLiteral("color")).toString();

        m_aiTimer.disconnect();
        connect(&m_aiTimer, &QTimer::timeout, this, [this, roleName, roleAvatar, roleColor, trimmed]() {
            m_aiThinking = false;
            m_aiThinkingRole.clear();
            emit aiThinkingChanged();

            QString reply;
            if (roleName.contains(QStringLiteral("代码"))) {
                reply = QStringLiteral("针对「%1」的审阅建议：确保跨线程回调只持有 `std::weak_ptr<Room>`，并在锁外执行序列化 I/O：\n```C++20\nif (auto room = weakRoom.lock()) {\n    room->broadcast(frameJson);\n}\n```").arg(trimmed.left(28));
            } else if (roleName.contains(QStringLiteral("考官"))) {
                reply = QStringLiteral("追问：如果同时发起 10 个 `@%1` 请求，而服务端 AI 并发上限为 2 且有限队列满载时，客户端收到拒绝帧后如何向房间成员透明反馈而不丢失普通消息顺序？").arg(roleName);
            } else if (roleName.contains(QStringLiteral("译"))) {
                reply = QStringLiteral("[Translation] %1 — Processed in isolated stateless prompt context without room history.").arg(trimmed);
            } else {
                reply = QStringLiteral("收到关于「%1」的提问。本条回复仅基于当前单条输入与本地角色指令生成，未附带房间历史上下文。").arg(trimmed.left(32));
            }

            const QDateTime rNow = QDateTime::currentDateTime();
            PreviewMessageModel::Entry aiEntry;
            aiEntry.id = QStringLiteral("m_%1").arg(++m_nextId);
            aiEntry.senderName = roleName;
            aiEntry.senderAvatar = roleAvatar.isEmpty() ? roleName.left(1) : roleAvatar;
            aiEntry.senderColor = roleColor.isEmpty() ? QStringLiteral("#2B5F82") : roleColor;
            aiEntry.kind = QStringLiteral("ai");
            aiEntry.timestamp = rNow.toString(QStringLiteral("HH:mm"));
            aiEntry.rawText = reply;
            aiEntry.segments = PreviewMessageModel::parseSegments(reply);
            aiEntry.isOwn = false;
            aiEntry.epochMinutes = rNow.time().hour() * 60 + rNow.time().minute();
            m_messages->appendEntry(aiEntry);
        });
        m_aiTimer.start(1100);
    }

    return true;
}

QString MockChatBackend::saveRole(const QString &roleId,
                                  const QString &name,
                                  const QString &avatar,
                                  const QString &color,
                                  const QString &prompt)
{
    const QString n = name.trimmed();
    const QString p = prompt.trimmed();
    if (n.isEmpty() || n.size() > 24 || p.isEmpty() || p.size() > 1500)
        return QString();

    const QString av = avatar.trimmed().isEmpty() ? n.left(1).toUpper() : avatar.trimmed().left(2).toUpper();
    const QString col = color.trimmed().isEmpty() ? QStringLiteral("#2B5F82") : color.trimmed();

    if (!roleId.isEmpty()) {
        for (int i = 0; i < m_roles.size(); ++i) {
            QVariantMap m = m_roles.at(i).toMap();
            if (m.value(QStringLiteral("id")).toString() == roleId) {
                m.insert(QStringLiteral("name"), n);
                m.insert(QStringLiteral("avatar"), av);
                m.insert(QStringLiteral("color"), col);
                m.insert(QStringLiteral("prompt"), p);
                m_roles[i] = m;
                emit rolesChanged();
                return roleId;
            }
        }
    }

    const QString newId = QStringLiteral("role_%1").arg(++m_nextId);
    QVariantMap m;
    m.insert(QStringLiteral("id"), newId);
    m.insert(QStringLiteral("name"), n);
    m.insert(QStringLiteral("avatar"), av);
    m.insert(QStringLiteral("color"), col);
    m.insert(QStringLiteral("prompt"), p);
    m_roles.append(m);
    emit rolesChanged();
    return newId;
}

void MockChatBackend::deleteRole(const QString &roleId)
{
    for (int i = 0; i < m_roles.size(); ++i) {
        if (m_roles.at(i).toMap().value(QStringLiteral("id")).toString() == roleId) {
            m_roles.removeAt(i);
            emit rolesChanged();
            return;
        }
    }
}

void MockChatBackend::clearError()
{
    if (m_errorMessage.isEmpty())
        return;
    m_errorMessage.clear();
    emit errorMessageChanged();
}

void MockChatBackend::clearMessages()
{
    m_messages->clear();
}

void MockChatBackend::copyToClipboard(const QString &text)
{
    if (QClipboard *cb = QGuiApplication::clipboard())
        cb->setText(text);
}

void MockChatBackend::applyPreviewPreset(const QString &preset)
{
    m_aiTimer.stop();
    m_connectTimer.stop();

    if (preset == QLatin1String("join")) {
        leaveRoom();
        return;
    }

    if (!m_inRoom) {
        m_inRoom = true;
        emit inRoomChanged();
    }

    if (preset == QLatin1String("empty")) {
        m_connectionState = QStringLiteral("connected");
        emit connectionStateChanged();
        m_aiThinking = false;
        m_aiThinkingRole.clear();
        emit aiThinkingChanged();
        clearError();
        m_currentRoom = QStringLiteral("fresh-room");
        updateRecentRooms(m_currentRoom);
        emit currentRoomChanged();
        rebuildOnlineUsers();
        populateRoomData(m_currentRoom);
        return;
    }

    // Ensure rich room is loaded for other presets
    if (m_currentRoom == QLatin1String("fresh-room")) {
        m_currentRoom = QStringLiteral("cpp-backend");
        updateRecentRooms(m_currentRoom);
        emit currentRoomChanged();
        rebuildOnlineUsers();
        populateRoomData(m_currentRoom);
    }

    if (preset == QLatin1String("normal")) {
        m_connectionState = QStringLiteral("connected");
        emit connectionStateChanged();
        m_aiThinking = false;
        m_aiThinkingRole.clear();
        emit aiThinkingChanged();
        clearError();
    } else if (preset == QLatin1String("thinking")) {
        m_connectionState = QStringLiteral("connected");
        emit connectionStateChanged();
        clearError();
        m_aiThinking = true;
        m_aiThinkingRole = QStringLiteral("答辩考官");
        emit aiThinkingChanged();
    } else if (preset == QLatin1String("connecting")) {
        clearError();
        m_aiThinking = false;
        emit aiThinkingChanged();
        m_connectionState = QStringLiteral("connecting");
        emit connectionStateChanged();
    } else if (preset == QLatin1String("disconnected")) {
        clearError();
        m_aiThinking = false;
        emit aiThinkingChanged();
        m_connectionState = QStringLiteral("disconnected");
        emit connectionStateChanged();
    } else if (preset == QLatin1String("error")) {
        m_connectionState = QStringLiteral("connected");
        emit connectionStateChanged();
        m_errorMessage = QStringLiteral("AI 并发请求队列已满（上限 2 并发），请稍后重试，普通聊天广播不受影响。");
        emit errorMessageChanged();
    }
}
