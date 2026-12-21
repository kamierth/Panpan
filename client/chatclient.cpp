#include "chatclient.h"

#include "messagemodel.h"

#include <QWebSocket>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QDateTime>
#include <QSettings>
#include <QAbstractSocket>
#include <QVariantMap>
#include <QUrl>

namespace {
const QUrl kServerUrl(QStringLiteral("ws://127.0.0.1:8090/ws"));
constexpr int kMinNameLen = 1;
constexpr int kMaxNameRoomLen = 24;
constexpr int kMaxTextLen = 2000;
constexpr int kMaxPromptLen = 1500;
}

ChatClient::ChatClient(QObject *parent)
    : QObject(parent)
    , m_messages(new MessageModel(this))
{
    loadRoles();
}

ChatClient::~ChatClient()
{
    if (m_socket) {
        m_socket->disconnect(this);
        m_socket->abort();
        delete m_socket;
        m_socket = nullptr;
    }
}

QAbstractItemModel *ChatClient::messages() const
{
    return m_messages;
}

void ChatClient::join(const QString &name, const QString &room)
{
    if (m_busy)
        return;

    const QString trimmedName = name.trimmed();
    const QString trimmedRoom = room.trimmed();

    if (trimmedName.size() < kMinNameLen || trimmedName.size() > kMaxNameRoomLen
        || trimmedRoom.size() < kMinNameLen || trimmedRoom.size() > kMaxNameRoomLen) {
        setError(QStringLiteral("昵称与房间名需为 1–24 个字符"));
        return;
    }

    cleanupSocket();

    setName(trimmedName);
    setRoom(trimmedRoom);
    setError(QString());
    setConnected(false);
    setAiReady(false);
    setUsers(QStringList());
    setBusy(true);

    m_socket = new QWebSocket();
    connect(m_socket, &QWebSocket::connected, this, &ChatClient::onConnected);
    connect(m_socket, &QWebSocket::disconnected, this, &ChatClient::onDisconnected);
    connect(m_socket, &QWebSocket::textMessageReceived, this, &ChatClient::onTextMessageReceived);
    connect(m_socket, &QWebSocket::errorOccurred, this, [this](QAbstractSocket::SocketError) {
        if (m_busy && !m_connected && m_socket) {
            setError(m_socket->errorString());
            setBusy(false);
            cleanupSocket();
        }
    });

    m_socket->open(kServerUrl);
}

void ChatClient::leave()
{
    m_leaving = true;
    setBusy(false);
    setConnected(false);
    setAiReady(false);
    if (!m_users.isEmpty())
        setUsers(QStringList());

    if (m_socket && m_socket->state() != QAbstractSocket::UnconnectedState) {
        m_socket->close(QWebSocketProtocol::CloseCodeNormal, QStringLiteral("leave"));
    } else {
        cleanupSocket();
        m_leaving = false;
    }
}

bool ChatClient::send(const QString &text, int roleIndex)
{
    if (!m_connected || !m_socket) {
        setError(QStringLiteral("尚未进入房间"));
        return false;
    }

    if (text.isEmpty() || text.size() > kMaxTextLen) {
        setError(QStringLiteral("消息需为 1–2000 个字符"));
        return false;
    }

    if (roleIndex < -1 || roleIndex >= m_roles.size()) {
        setError(QStringLiteral("无效的角色"));
        return false;
    }

    QJsonObject object;
    if (roleIndex == -1) {
        object.insert(QStringLiteral("type"), QStringLiteral("say"));
        object.insert(QStringLiteral("text"), text);
    } else {
        const QVariantMap role = m_roles.at(roleIndex).toMap();
        object.insert(QStringLiteral("type"), QStringLiteral("ask"));
        object.insert(QStringLiteral("text"), text);
        object.insert(QStringLiteral("role"), role.value(QStringLiteral("name")).toString());
        object.insert(QStringLiteral("prompt"), role.value(QStringLiteral("prompt")).toString());
    }
    sendObject(object);
    return true;
}

bool ChatClient::saveRole(int index, const QString &name, const QString &prompt)
{
    const QString trimmedName = name.trimmed();
    if (trimmedName.size() < kMinNameLen || trimmedName.size() > kMaxNameRoomLen) {
        setError(QStringLiteral("角色名需为 1–24 个字符"));
        return false;
    }
    if (prompt.size() < kMinNameLen || prompt.size() > kMaxPromptLen) {
        setError(QStringLiteral("提示词需为 1–1500 个字符"));
        return false;
    }

    QVariantList roles = m_roles;
    QVariantMap role;
    role.insert(QStringLiteral("name"), trimmedName);
    role.insert(QStringLiteral("prompt"), prompt);

    if (index == -1) {
        roles.append(QVariant::fromValue(role));
    } else if (index >= 0 && index < roles.size()) {
        roles[index] = QVariant::fromValue(role);
    } else {
        setError(QStringLiteral("无效的角色序号"));
        return false;
    }

    setRoles(roles);
    saveRoles();
    return true;
}

void ChatClient::removeRole(int index)
{
    if (index < 0 || index >= m_roles.size())
        return;

    QVariantList roles = m_roles;
    roles.removeAt(index);
    setRoles(roles);
    saveRoles();
}

void ChatClient::clearError()
{
    setError(QString());
}

void ChatClient::onConnected()
{
    QJsonObject object;
    object.insert(QStringLiteral("type"), QStringLiteral("join"));
    object.insert(QStringLiteral("room"), m_room);
    object.insert(QStringLiteral("name"), m_name);
    sendObject(object);
}

void ChatClient::onDisconnected()
{
    const bool wasConnected = m_connected;

    setBusy(false);
    setConnected(false);
    if (!m_users.isEmpty())
        setUsers(QStringList());

    if (m_leaving) {
        m_leaving = false;
    } else if (wasConnected) {
        setError(QStringLiteral("连接已断开"));
    }

    cleanupSocket();
}

void ChatClient::onTextMessageReceived(const QString &message)
{
    QJsonParseError parseError;
    const QJsonDocument document = QJsonDocument::fromJson(message.toUtf8(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !document.isObject())
        return;

    const QJsonObject object = document.object();
    const QString type = object.value(QStringLiteral("type")).toString();

    if (type == QLatin1String("welcome"))
        handleWelcome(object);
    else if (type == QLatin1String("users"))
        handleUsers(object);
    else if (type == QLatin1String("message"))
        handleMessage(object);
    else if (type == QLatin1String("error"))
        handleError(object);
}

void ChatClient::handleWelcome(const QJsonObject &object)
{
    setName(object.value(QStringLiteral("name")).toString());
    setRoom(object.value(QStringLiteral("room")).toString());
    setAiReady(object.value(QStringLiteral("aiReady")).toBool());

    QStringList users;
    const QJsonArray usersArray = object.value(QStringLiteral("users")).toArray();
    users.reserve(usersArray.size());
    for (const QJsonValue &value : usersArray)
        users.append(value.toString());
    setUsers(users);

    m_messages->clear();
    const QJsonArray history = object.value(QStringLiteral("history")).toArray();
    for (const QJsonValue &value : history) {
        if (value.isObject())
            appendMessage(value.toObject());
    }

    setBusy(false);
    setConnected(true);
}

void ChatClient::handleUsers(const QJsonObject &object)
{
    if (!m_connected)
        return;

    QStringList users;
    const QJsonArray usersArray = object.value(QStringLiteral("users")).toArray();
    users.reserve(usersArray.size());
    for (const QJsonValue &value : usersArray)
        users.append(value.toString());
    setUsers(users);
}

void ChatClient::handleMessage(const QJsonObject &object)
{
    if (!m_connected)
        return;

    appendMessage(object);
}

void ChatClient::handleError(const QJsonObject &object)
{
    setError(object.value(QStringLiteral("message")).toString());
    if (m_busy && !m_connected) {
        // 入房被拒绝：结束本次连接，允许再次 join。
        setBusy(false);
        if (m_socket && m_socket->state() != QAbstractSocket::UnconnectedState)
            m_socket->close(QWebSocketProtocol::CloseCodeNormal);
    }
}

void ChatClient::appendMessage(const QJsonObject &object)
{
    const qint64 timestamp = static_cast<qint64>(object.value(QStringLiteral("ts")).toDouble());
    m_messages->addMessage(object.value(QStringLiteral("name")).toString(),
                           object.value(QStringLiteral("text")).toString(),
                           object.value(QStringLiteral("kind")).toString(),
                           object.value(QStringLiteral("role")).toString(),
                           QDateTime::fromMSecsSinceEpoch(timestamp).toString(QStringLiteral("HH:mm")));
}

void ChatClient::sendObject(const QJsonObject &object)
{
    if (!m_socket || m_socket->state() != QAbstractSocket::ConnectedState)
        return;
    m_socket->sendTextMessage(QString::fromUtf8(QJsonDocument(object).toJson(QJsonDocument::Compact)));
}

void ChatClient::cleanupSocket()
{
    if (!m_socket)
        return;
    m_socket->disconnect(this);
    m_socket->deleteLater();
    m_socket = nullptr;
}

void ChatClient::setConnected(bool value)
{
    if (m_connected == value)
        return;
    m_connected = value;
    emit connectedChanged();
}

void ChatClient::setBusy(bool value)
{
    if (m_busy == value)
        return;
    m_busy = value;
    emit busyChanged();
}

void ChatClient::setAiReady(bool value)
{
    if (m_aiReady == value)
        return;
    m_aiReady = value;
    emit aiReadyChanged();
}

void ChatClient::setName(const QString &value)
{
    if (m_name == value)
        return;
    m_name = value;
    emit nameChanged();
}

void ChatClient::setRoom(const QString &value)
{
    if (m_room == value)
        return;
    m_room = value;
    emit roomChanged();
}

void ChatClient::setError(const QString &value)
{
    if (m_error == value)
        return;
    m_error = value;
    emit errorChanged();
}

void ChatClient::setUsers(const QStringList &value)
{
    if (m_users == value)
        return;
    m_users = value;
    emit usersChanged();
}

void ChatClient::setRoles(const QVariantList &value)
{
    if (m_roles == value)
        return;
    m_roles = value;
    emit rolesChanged();
}

void ChatClient::loadRoles()
{
    QSettings settings;
    m_roles = settings.value(QStringLiteral("roles")).toList();
    if (!settings.contains(QStringLiteral("roles"))) {
        m_roles = defaultRoles();
        saveRoles();
    }
}

void ChatClient::saveRoles()
{
    QSettings settings;
    settings.setValue(QStringLiteral("roles"), m_roles);
}

QVariantList ChatClient::defaultRoles() const
{
    QVariantList roles;

    QVariantMap translator;
    translator.insert(QStringLiteral("name"), QStringLiteral("翻译官"));
    translator.insert(QStringLiteral("prompt"), QStringLiteral("你是翻译助手：中文译成英文，英文译成中文，只输出译文。"));
    roles.append(QVariant::fromValue(translator));

    QVariantMap coder;
    coder.insert(QStringLiteral("name"), QStringLiteral("代码助手"));
    coder.insert(QStringLiteral("prompt"), QStringLiteral("你是资深程序员，回答简洁，优先给出可运行代码。"));
    roles.append(QVariant::fromValue(coder));

    QVariantMap advisor;
    advisor.insert(QStringLiteral("name"), QStringLiteral("生活顾问"));
    advisor.insert(QStringLiteral("prompt"), QStringLiteral("你是生活顾问，给出实用、稳妥的建议。"));
    roles.append(QVariant::fromValue(advisor));

    return roles;
}
