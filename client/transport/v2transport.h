#pragma once

// RelayChat V2 账号聊天传输层（独立于现有 /ws UI，不接入 UI、不改 CMake）。
// 依赖：Qt 6.12 模块 Core + Network（WebSockets）。QWebSocket 连接 ws://127.0.0.1:8090/v2/ws。
// 本层只负责「协议帧 <-> 类型化信号」，不保存密码、不落盘任何会话状态。

#include <QObject>
#include <QHash>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QUrl>
#include <QVariantList>
#include <QVariantMap>
#include <QJsonObject>
#include <QJsonArray>
#include <QMetaType>

class QWebSocket;

namespace relay {

// ---- 协议值类型（与 V2.md 的 User/Group/Message 一一对应） ----

// User = {uid,name,avatar}；avatar 为资源名 user_01..user_06。
struct V2User
{
    Q_GADGET
    Q_PROPERTY(QString uid MEMBER uid CONSTANT)
    Q_PROPERTY(QString name MEMBER name CONSTANT)
    Q_PROPERTY(QString avatar MEMBER avatar CONSTANT)
public:
    QString uid;
    QString name;
    QString avatar;

    bool isValid() const { return !uid.isEmpty(); }
    static V2User fromJson(const QJsonObject &o);
    QVariantMap toMap() const;
};

// Group = {gid,name,owner}
struct V2Group
{
    Q_GADGET
    Q_PROPERTY(QString gid MEMBER gid CONSTANT)
    Q_PROPERTY(QString name MEMBER name CONSTANT)
    Q_PROPERTY(QString owner MEMBER owner CONSTANT)
public:
    QString gid;
    QString name;
    QString owner;

    bool isValid() const { return !gid.isEmpty(); }
    static V2Group fromJson(const QJsonObject &o);
    QVariantMap toMap() const;
};

// Message = {mid,kind,target,from,name,avatar,text,ts}
// mid 全局递增数字字符串；kind 为 dm 或 group；dm 的 target 为对方 uid，group 的 target 为 gid。
struct V2Message
{
    Q_GADGET
    Q_PROPERTY(QString mid MEMBER mid CONSTANT)
    Q_PROPERTY(QString kind MEMBER kind CONSTANT)
    Q_PROPERTY(QString target MEMBER target CONSTANT)
    Q_PROPERTY(QString from MEMBER from CONSTANT)
    Q_PROPERTY(QString name MEMBER name CONSTANT)
    Q_PROPERTY(QString avatar MEMBER avatar CONSTANT)
    Q_PROPERTY(QString text MEMBER text CONSTANT)
    Q_PROPERTY(qint64 ts MEMBER ts CONSTANT)
public:
    QString mid;
    QString kind;   // "dm" | "group"
    QString target; // 收件人 uid 或群 gid
    QString from;   // 发件人 uid
    QString name;   // 发件人名称
    QString avatar; // 发件人头像资源名
    QString text;
    qint64 ts = 0;  // 毫秒时间戳

    static V2Message fromJson(const QJsonObject &o);
    QVariantMap toMap() const;
};

// ---- 传输层 ----
class V2Transport : public QObject
{
    Q_OBJECT

    Q_PROPERTY(QString url READ url WRITE setUrl NOTIFY urlChanged)
    Q_PROPERTY(bool connected READ connected NOTIFY connectedChanged)
    Q_PROPERTY(bool connecting READ connecting NOTIFY connectingChanged)
    Q_PROPERTY(QString uid READ uid NOTIFY uidChanged)
    Q_PROPERTY(V2User me READ me NOTIFY meChanged)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)

public:
    explicit V2Transport(QObject *parent = nullptr);
    ~V2Transport() override;

    QString url() const { return m_url; }
    void setUrl(const QString &url);

    bool connected() const { return m_connected; }
    bool connecting() const { return m_connecting; }
    QString uid() const { return m_uid; }
    V2User me() const { return m_me; }
    QString error() const { return m_error; }

    // 连接生命周期
    Q_INVOKABLE void connectToServer();
    Q_INVOKABLE void disconnectFromServer();   // 登出 = 断开连接
    Q_INVOKABLE void logout() { disconnectFromServer(); }

    // 全部协议操作。返回 false 表示本地校验未通过（error 属性已设置，不会发出请求）。
    Q_INVOKABLE bool registerAccount(const QString &name, const QString &password, const QString &avatar);
    Q_INVOKABLE bool login(const QString &uid, const QString &password);
    Q_INVOKABLE bool updateProfile(const QString &name, const QString &avatar);
    Q_INVOKABLE bool queryUser(const QString &uid);
    Q_INVOKABLE bool createGroup(const QString &name);
    Q_INVOKABLE bool joinGroup(const QString &gid);
    Q_INVOKABLE bool queryGroup(const QString &gid);
    Q_INVOKABLE bool requestList();
    Q_INVOKABLE bool sendMessage(const QString &kind, const QString &target, const QString &text);
    Q_INVOKABLE bool fetchHistory(const QString &kind, const QString &target, const QString &before = QString());

signals:
    void urlChanged();
    void connectedChanged();
    void connectingChanged();
    void uidChanged();
    void meChanged();
    void errorChanged();

    // 各操作的成功回包（data 已展开为类型）。
    void registered(V2User user);
    void loggedIn(V2User user);
    void profileUpdated(V2User user);
    void userFetched(V2User user);
    void groupCreated(V2Group group);
    void groupJoined(V2Group group);
    void groupFetched(V2Group group, QVariantList members); // members: V2User 的 map 列表
    void listed(QVariantList groups, QVariantList peers);   // groups: V2Group map；peers: V2User map
    void messageSent(V2Message message);
    void historyFetched(QString kind, QString target, QVariantList messages); // messages: V2Message map
    void requestFailed(QString id, QString op, QString message);              // 服务端 {type:"error"}，message 中文可显示

    // 服务端推送 {type:"message"}，已按 mid 去重。
    void messageReceived(V2Message message);

private slots:
    void onConnected();
    void onDisconnected();
    void onTextMessageReceived(const QString &text);
    void onSocketError();

private:
    void handleOk(const QJsonObject &object);
    void handleError(const QJsonObject &object);
    void handlePush(const QJsonObject &object);

    bool sendRequest(const QString &op, const QJsonObject &params);
    bool markSeen(const QString &mid);   // 返回 true 表示首次见到该 mid
    void clearSessionState();
    void cleanupSocket();

    void setConnected(bool value);
    void setConnecting(bool value);
    void setUid(const QString &value);
    void setMe(const V2User &value);
    void setError(const QString &value);

    bool validName(const QString &raw, QString *trimmed) const;
    bool validPassword(const QString &password) const;
    bool validAvatar(const QString &avatar) const;
    bool validKind(const QString &kind) const;
    bool validTarget(const QString &target) const;
    bool validText(const QString &text) const;

    static QVariantList userList(const QJsonArray &array);
    static QVariantList groupList(const QJsonArray &array);
    static QVariantList messageList(const QJsonArray &array);

    QString m_url;
    bool m_connected = false;
    bool m_connecting = false;
    bool m_manualClose = false;

    QString m_uid;
    V2User m_me;
    QString m_error;
    quint64 m_seq = 0;

    QHash<QString, QJsonObject> m_pending; // 请求 id -> 原始请求 {op,...params}
    QSet<QString> m_seenMids;              // 已投递消息 mid，去重
    QStringList m_midOrder;                // mid 入队顺序，用于有界淘汰

    QWebSocket *m_socket = nullptr;
};

} // namespace relay

Q_DECLARE_METATYPE(relay::V2User)
Q_DECLARE_METATYPE(relay::V2Group)
Q_DECLARE_METATYPE(relay::V2Message)
