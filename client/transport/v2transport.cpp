#include "v2transport.h"

#include <QWebSocket>
#include <QAbstractSocket>
#include <QJsonDocument>
#include <QJsonValue>

namespace relay {

namespace {
const QString kDefaultUrl = QStringLiteral("ws://127.0.0.1:8090/v2/ws");
constexpr int kMinNameLen = 1;
constexpr int kMaxNameLen = 24;      // 名称 1–24 字
constexpr int kMinPasswordBytes = 8;
constexpr int kMaxPasswordBytes = 128; // 密码 8–128 字节
constexpr int kMinTextLen = 1;
constexpr int kMaxTextLen = 2000;    // 消息 1–2000 字
constexpr int kSeenMidsCap = 512;    // 去重集合有界容量
}

// ---- 值类型 ----

V2User V2User::fromJson(const QJsonObject &o)
{
    V2User u;
    u.uid = o.value(QStringLiteral("uid")).toString();
    u.name = o.value(QStringLiteral("name")).toString();
    u.avatar = o.value(QStringLiteral("avatar")).toString();
    return u;
}

QVariantMap V2User::toMap() const
{
    QVariantMap m;
    m.insert(QStringLiteral("uid"), uid);
    m.insert(QStringLiteral("name"), name);
    m.insert(QStringLiteral("avatar"), avatar);
    return m;
}

V2Group V2Group::fromJson(const QJsonObject &o)
{
    V2Group g;
    g.gid = o.value(QStringLiteral("gid")).toString();
    g.name = o.value(QStringLiteral("name")).toString();
    g.owner = o.value(QStringLiteral("owner")).toString();
    return g;
}

QVariantMap V2Group::toMap() const
{
    QVariantMap m;
    m.insert(QStringLiteral("gid"), gid);
    m.insert(QStringLiteral("name"), name);
    m.insert(QStringLiteral("owner"), owner);
    return m;
}

V2Message V2Message::fromJson(const QJsonObject &o)
{
    V2Message msg;
    msg.mid = o.value(QStringLiteral("mid")).toString();
    msg.kind = o.value(QStringLiteral("kind")).toString();
    msg.target = o.value(QStringLiteral("target")).toString();
    msg.from = o.value(QStringLiteral("from")).toString();
    msg.name = o.value(QStringLiteral("name")).toString();
    msg.avatar = o.value(QStringLiteral("avatar")).toString();
    msg.text = o.value(QStringLiteral("text")).toString();
    msg.ts = static_cast<qint64>(o.value(QStringLiteral("ts")).toDouble());
    return msg;
}

QVariantMap V2Message::toMap() const
{
    QVariantMap m;
    m.insert(QStringLiteral("mid"), mid);
    m.insert(QStringLiteral("kind"), kind);
    m.insert(QStringLiteral("target"), target);
    m.insert(QStringLiteral("from"), from);
    m.insert(QStringLiteral("name"), name);
    m.insert(QStringLiteral("avatar"), avatar);
    m.insert(QStringLiteral("text"), text);
    m.insert(QStringLiteral("ts"), ts);
    return m;
}

// ---- 传输层 ----

V2Transport::V2Transport(QObject *parent)
    : QObject(parent)
    , m_url(kDefaultUrl)
{
    qRegisterMetaType<V2User>();
    qRegisterMetaType<V2Group>();
    qRegisterMetaType<V2Message>();
}

V2Transport::~V2Transport()
{
    cleanupSocket();
}

void V2Transport::setUrl(const QString &url)
{
    if (m_url == url)
        return;
    m_url = url;
    emit urlChanged();
}

void V2Transport::connectToServer()
{
    if (m_socket && m_socket->state() != QAbstractSocket::UnconnectedState)
        return;

    cleanupSocket();
    m_manualClose = false;
    setError(QString());

    m_socket = new QWebSocket();
    connect(m_socket, &QWebSocket::connected, this, &V2Transport::onConnected);
    connect(m_socket, &QWebSocket::disconnected, this, &V2Transport::onDisconnected);
    connect(m_socket, &QWebSocket::textMessageReceived, this, &V2Transport::onTextMessageReceived);
    connect(m_socket, &QWebSocket::errorOccurred, this, &V2Transport::onSocketError);

    setConnecting(true);
    m_socket->open(QUrl(m_url));
}

void V2Transport::disconnectFromServer()
{
    m_manualClose = true;
    if (m_socket && m_socket->state() != QAbstractSocket::UnconnectedState) {
        m_socket->close(QWebSocketProtocol::CloseCodeNormal, QStringLiteral("logout"));
    } else {
        m_manualClose = false;
        setConnecting(false);
        setConnected(false);
        clearSessionState();
        cleanupSocket();
    }
}

// ---- 请求封装 ----

bool V2Transport::registerAccount(const QString &name, const QString &password, const QString &avatar)
{
    QString trimmed;
    if (!validName(name, &trimmed) || !validPassword(password) || !validAvatar(avatar))
        return false;

    QJsonObject params;
    params.insert(QStringLiteral("name"), trimmed);
    params.insert(QStringLiteral("password"), password);
    params.insert(QStringLiteral("avatar"), avatar);
    return sendRequest(QStringLiteral("register"), params);
}

bool V2Transport::login(const QString &uid, const QString &password)
{
    if (!validTarget(uid) || !validPassword(password))
        return false;

    QJsonObject params;
    params.insert(QStringLiteral("uid"), uid.trimmed());
    params.insert(QStringLiteral("password"), password);
    return sendRequest(QStringLiteral("login"), params);
}

bool V2Transport::updateProfile(const QString &name, const QString &avatar)
{
    QString trimmed;
    if (!validName(name, &trimmed) || !validAvatar(avatar))
        return false;

    QJsonObject params;
    params.insert(QStringLiteral("name"), trimmed);
    params.insert(QStringLiteral("avatar"), avatar);
    return sendRequest(QStringLiteral("profile"), params);
}

bool V2Transport::queryUser(const QString &uid)
{
    if (!validTarget(uid))
        return false;

    QJsonObject params;
    params.insert(QStringLiteral("uid"), uid.trimmed());
    return sendRequest(QStringLiteral("user"), params);
}

bool V2Transport::createGroup(const QString &name)
{
    QString trimmed;
    if (!validName(name, &trimmed))
        return false;

    QJsonObject params;
    params.insert(QStringLiteral("name"), trimmed);
    return sendRequest(QStringLiteral("create"), params);
}

bool V2Transport::joinGroup(const QString &gid)
{
    if (!validTarget(gid))
        return false;

    QJsonObject params;
    params.insert(QStringLiteral("gid"), gid.trimmed());
    return sendRequest(QStringLiteral("join"), params);
}

bool V2Transport::queryGroup(const QString &gid)
{
    if (!validTarget(gid))
        return false;

    QJsonObject params;
    params.insert(QStringLiteral("gid"), gid.trimmed());
    return sendRequest(QStringLiteral("group"), params);
}

bool V2Transport::requestList()
{
    return sendRequest(QStringLiteral("list"), QJsonObject());
}

bool V2Transport::sendMessage(const QString &kind, const QString &target, const QString &text)
{
    if (!validKind(kind) || !validTarget(target) || !validText(text))
        return false;

    QJsonObject params;
    params.insert(QStringLiteral("kind"), kind);
    params.insert(QStringLiteral("target"), target.trimmed());
    params.insert(QStringLiteral("text"), text);
    return sendRequest(QStringLiteral("send"), params);
}

bool V2Transport::fetchHistory(const QString &kind, const QString &target, const QString &before)
{
    if (!validKind(kind) || !validTarget(target))
        return false;

    QJsonObject params;
    params.insert(QStringLiteral("kind"), kind);
    params.insert(QStringLiteral("target"), target.trimmed());
    if (!before.isEmpty())
        params.insert(QStringLiteral("before"), before);
    return sendRequest(QStringLiteral("history"), params);
}

// ---- 连接事件 ----

void V2Transport::onConnected()
{
    setConnecting(false);
    setConnected(true);
    setError(QString());
}

void V2Transport::onDisconnected()
{
    const bool manual = m_manualClose;
    m_manualClose = false;
    const bool wasConnected = m_connected;

    setConnecting(false);
    setConnected(false);
    clearSessionState();
    if (!manual && wasConnected)
        setError(QStringLiteral("连接已断开"));

    cleanupSocket();
}

void V2Transport::onSocketError()
{
    if (m_connected || !m_connecting)
        return;

    setConnecting(false);
    setError(m_socket ? m_socket->errorString() : QStringLiteral("连接失败"));
    cleanupSocket();
}

// ---- 帧处理 ----

void V2Transport::onTextMessageReceived(const QString &text)
{
    QJsonParseError parseError;
    const QJsonDocument doc = QJsonDocument::fromJson(text.toUtf8(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !doc.isObject())
        return;

    const QJsonObject object = doc.object();
    const QString type = object.value(QStringLiteral("type")).toString();

    if (type == QLatin1String("ok"))
        handleOk(object);
    else if (type == QLatin1String("error"))
        handleError(object);
    else if (type == QLatin1String("message"))
        handlePush(object);
}

void V2Transport::handleOk(const QJsonObject &object)
{
    const QString id = object.value(QStringLiteral("id")).toString();
    const QJsonObject request = m_pending.take(id);
    const QString op = request.value(QStringLiteral("op")).toString().isEmpty()
                           ? object.value(QStringLiteral("op")).toString()
                           : request.value(QStringLiteral("op")).toString();
    const QJsonObject data = object.value(QStringLiteral("data")).toObject();

    if (op == QLatin1String("register") || op == QLatin1String("login")) {
        const V2User user = V2User::fromJson(data.value(QStringLiteral("user")).toObject());
        setUid(user.uid);
        setMe(user);
        if (op == QLatin1String("register"))
            emit registered(user);
        else
            emit loggedIn(user);
    } else if (op == QLatin1String("profile")) {
        const V2User user = V2User::fromJson(data.value(QStringLiteral("user")).toObject());
        setMe(user);
        emit profileUpdated(user);
    } else if (op == QLatin1String("user")) {
        emit userFetched(V2User::fromJson(data.value(QStringLiteral("user")).toObject()));
    } else if (op == QLatin1String("create")) {
        emit groupCreated(V2Group::fromJson(data.value(QStringLiteral("group")).toObject()));
    } else if (op == QLatin1String("join")) {
        emit groupJoined(V2Group::fromJson(data.value(QStringLiteral("group")).toObject()));
    } else if (op == QLatin1String("group")) {
        emit groupFetched(V2Group::fromJson(data.value(QStringLiteral("group")).toObject()),
                          userList(data.value(QStringLiteral("members")).toArray()));
    } else if (op == QLatin1String("list")) {
        emit listed(groupList(data.value(QStringLiteral("groups")).toArray()),
                    userList(data.value(QStringLiteral("peers")).toArray()));
    } else if (op == QLatin1String("send")) {
        const V2Message message = V2Message::fromJson(data.value(QStringLiteral("message")).toObject());
        markSeen(message.mid); // 记录 mid，使回声推送被去重
        emit messageSent(message);
    } else if (op == QLatin1String("history")) {
        emit historyFetched(request.value(QStringLiteral("kind")).toString(),
                            request.value(QStringLiteral("target")).toString(),
                            messageList(data.value(QStringLiteral("messages")).toArray()));
    }
}

void V2Transport::handleError(const QJsonObject &object)
{
    const QString id = object.value(QStringLiteral("id")).toString();
    const QJsonObject request = m_pending.take(id);
    const QString op = request.value(QStringLiteral("op")).toString().isEmpty()
                           ? object.value(QStringLiteral("op")).toString()
                           : request.value(QStringLiteral("op")).toString();
    const QString message = object.value(QStringLiteral("message")).toString();

    setError(message);
    emit requestFailed(id, op, message);
}

void V2Transport::handlePush(const QJsonObject &object)
{
    const V2Message message = V2Message::fromJson(object.value(QStringLiteral("message")).toObject());
    if (message.mid.isEmpty())
        return;
    if (!markSeen(message.mid)) // 与 messageSent 的去重按 mid 统一
        return;
    emit messageReceived(message);
}

// ---- 内部工具 ----

bool V2Transport::sendRequest(const QString &op, const QJsonObject &params)
{
    if (!m_connected || !m_socket || m_socket->state() != QAbstractSocket::ConnectedState) {
        setError(QStringLiteral("尚未连接服务器"));
        return false;
    }

    const QString id = QString::number(++m_seq);
    QJsonObject object;
    object.insert(QStringLiteral("id"), id);
    object.insert(QStringLiteral("op"), op);
    for (auto it = params.begin(); it != params.end(); ++it)
        object.insert(it.key(), it.value());

    m_pending.insert(id, object);
    m_socket->sendTextMessage(QString::fromUtf8(QJsonDocument(object).toJson(QJsonDocument::Compact)));
    return true;
}

bool V2Transport::markSeen(const QString &mid)
{
    if (mid.isEmpty() || m_seenMids.contains(mid))
        return false;

    m_seenMids.insert(mid);
    m_midOrder.append(mid);
    while (m_midOrder.size() > kSeenMidsCap)
        m_seenMids.remove(m_midOrder.takeFirst());
    return true;
}

void V2Transport::clearSessionState()
{
    m_pending.clear();
    m_seenMids.clear();
    m_midOrder.clear();
    setUid(QString());
    setMe(V2User());
}

void V2Transport::cleanupSocket()
{
    if (!m_socket)
        return;
    m_socket->disconnect(this);
    m_socket->abort();
    m_socket->deleteLater();
    m_socket = nullptr;
}

// ---- 校验 ----

bool V2Transport::validName(const QString &raw, QString *trimmed) const
{
    const QString t = raw.trimmed();
    if (t.size() < kMinNameLen || t.size() > kMaxNameLen) {
        setError(QStringLiteral("名称需为 1–24 个字符"));
        return false;
    }
    if (trimmed)
        *trimmed = t;
    return true;
}

bool V2Transport::validPassword(const QString &password) const
{
    const int bytes = password.toUtf8().size();
    if (bytes < kMinPasswordBytes || bytes > kMaxPasswordBytes) {
        setError(QStringLiteral("密码需为 8–128 字节"));
        return false;
    }
    return true;
}

bool V2Transport::validAvatar(const QString &avatar) const
{
    for (int i = 1; i <= 6; ++i) {
        if (avatar == QStringLiteral("user_%1").arg(i, 2, 10, QLatin1Char('0')))
            return true;
    }
    setError(QStringLiteral("头像需为 user_01–user_06"));
    return false;
}

bool V2Transport::validKind(const QString &kind) const
{
    if (kind == QLatin1String("dm") || kind == QLatin1String("group"))
        return true;
    setError(QStringLiteral("消息类型需为 dm 或 group"));
    return false;
}

bool V2Transport::validTarget(const QString &target) const
{
    if (target.trimmed().isEmpty()) {
        setError(QStringLiteral("缺少目标账号或群号"));
        return false;
    }
    return true;
}

bool V2Transport::validText(const QString &text) const
{
    if (text.size() < kMinTextLen || text.size() > kMaxTextLen) {
        setError(QStringLiteral("消息需为 1–2000 个字符"));
        return false;
    }
    return true;
}

// ---- 属性 setter ----

void V2Transport::setConnected(bool value)
{
    if (m_connected == value)
        return;
    m_connected = value;
    emit connectedChanged();
}

void V2Transport::setConnecting(bool value)
{
    if (m_connecting == value)
        return;
    m_connecting = value;
    emit connectingChanged();
}

void V2Transport::setUid(const QString &value)
{
    if (m_uid == value)
        return;
    m_uid = value;
    emit uidChanged();
}

void V2Transport::setMe(const V2User &value)
{
    if (m_me.uid == value.uid && m_me.name == value.name && m_me.avatar == value.avatar)
        return;
    m_me = value;
    emit meChanged();
}

void V2Transport::setError(const QString &value)
{
    if (m_error == value)
        return;
    m_error = value;
    emit errorChanged();
}

// ---- 列表转换 ----

QVariantList V2Transport::userList(const QJsonArray &array)
{
    QVariantList list;
    list.reserve(array.size());
    for (const QJsonValue &v : array) {
        if (v.isObject())
            list.append(V2User::fromJson(v.toObject()).toMap());
    }
    return list;
}

QVariantList V2Transport::groupList(const QJsonArray &array)
{
    QVariantList list;
    list.reserve(array.size());
    for (const QJsonValue &v : array) {
        if (v.isObject())
            list.append(V2Group::fromJson(v.toObject()).toMap());
    }
    return list;
}

QVariantList V2Transport::messageList(const QJsonArray &array)
{
    QVariantList list;
    list.reserve(array.size());
    for (const QJsonValue &v : array) {
        if (v.isObject())
            list.append(V2Message::fromJson(v.toObject()).toMap());
    }
    return list;
}

} // namespace relay
