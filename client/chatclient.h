#pragma once

#include <QObject>
#include <QAbstractItemModel>
#include <QStringList>
#include <QVariantList>

class QWebSocket;
class QJsonObject;
class MessageModel;

class ChatClient : public QObject
{
    Q_OBJECT

    Q_PROPERTY(bool connected READ connected NOTIFY connectedChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(bool aiReady READ aiReady NOTIFY aiReadyChanged)
    Q_PROPERTY(QString name READ name NOTIFY nameChanged)
    Q_PROPERTY(QString room READ room NOTIFY roomChanged)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)
    Q_PROPERTY(QStringList users READ users NOTIFY usersChanged)
    Q_PROPERTY(QVariantList roles READ roles NOTIFY rolesChanged)
    Q_PROPERTY(QAbstractItemModel *messages READ messages NOTIFY messagesChanged)

public:
    explicit ChatClient(QObject *parent = nullptr);
    ~ChatClient() override;

    bool connected() const { return m_connected; }
    bool busy() const { return m_busy; }
    bool aiReady() const { return m_aiReady; }
    QString name() const { return m_name; }
    QString room() const { return m_room; }
    QString error() const { return m_error; }
    QStringList users() const { return m_users; }
    QVariantList roles() const { return m_roles; }
    QAbstractItemModel *messages() const;

    Q_INVOKABLE void join(const QString &name, const QString &room);
    Q_INVOKABLE void leave();
    Q_INVOKABLE bool send(const QString &text, int roleIndex);
    Q_INVOKABLE bool saveRole(int index, const QString &name, const QString &prompt);
    Q_INVOKABLE void removeRole(int index);
    Q_INVOKABLE void clearError();

signals:
    void connectedChanged();
    void busyChanged();
    void aiReadyChanged();
    void nameChanged();
    void roomChanged();
    void errorChanged();
    void usersChanged();
    void rolesChanged();
    void messagesChanged();

private slots:
    void onConnected();
    void onDisconnected();
    void onTextMessageReceived(const QString &message);

private:
    void setConnected(bool value);
    void setBusy(bool value);
    void setAiReady(bool value);
    void setName(const QString &value);
    void setRoom(const QString &value);
    void setError(const QString &value);
    void setUsers(const QStringList &value);
    void setRoles(const QVariantList &value);

    void cleanupSocket();
    void sendObject(const QJsonObject &object);
    void handleWelcome(const QJsonObject &object);
    void handleUsers(const QJsonObject &object);
    void handleMessage(const QJsonObject &object);
    void handleError(const QJsonObject &object);
    void appendMessage(const QJsonObject &object);

    void loadRoles();
    void saveRoles();
    QVariantList defaultRoles() const;

    bool m_connected = false;
    bool m_busy = false;
    bool m_aiReady = false;
    bool m_leaving = false;

    QString m_name;
    QString m_room;
    QString m_error;
    QStringList m_users;
    QVariantList m_roles;

    MessageModel *m_messages = nullptr;
    QWebSocket *m_socket = nullptr;
};
