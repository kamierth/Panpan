#pragma once

#include <QObject>
#include <QAbstractItemModel>
#include <QVariantList>
#include <QString>
#include <QTimer>

class PreviewMessageModel;

class MockChatBackend : public QObject
{
    Q_OBJECT

    Q_PROPERTY(bool inRoom READ inRoom NOTIFY inRoomChanged)
    Q_PROPERTY(QString connectionState READ connectionState NOTIFY connectionStateChanged)
    Q_PROPERTY(bool aiReady READ aiReady NOTIFY aiReadyChanged)
    Q_PROPERTY(bool aiThinking READ aiThinking NOTIFY aiThinkingChanged)
    Q_PROPERTY(QString aiThinkingRole READ aiThinkingRole NOTIFY aiThinkingChanged)
    Q_PROPERTY(QString userName READ userName NOTIFY userNameChanged)
    Q_PROPERTY(QString currentRoom READ currentRoom NOTIFY currentRoomChanged)
    Q_PROPERTY(QString roomTopic READ roomTopic NOTIFY currentRoomChanged)
    Q_PROPERTY(QString serverEndpoint READ serverEndpoint CONSTANT)
    Q_PROPERTY(QString errorMessage READ errorMessage NOTIFY errorMessageChanged)
    Q_PROPERTY(QVariantList onlineUsers READ onlineUsers NOTIFY onlineUsersChanged)
    Q_PROPERTY(QVariantList recentRooms READ recentRooms NOTIFY recentRoomsChanged)
    Q_PROPERTY(QVariantList roles READ roles NOTIFY rolesChanged)
    Q_PROPERTY(QAbstractItemModel *messages READ messages CONSTANT)

public:
    explicit MockChatBackend(QObject *parent = nullptr);

    bool inRoom() const { return m_inRoom; }
    QString connectionState() const { return m_connectionState; }
    bool aiReady() const { return m_aiReady; }
    bool aiThinking() const { return m_aiThinking; }
    QString aiThinkingRole() const { return m_aiThinkingRole; }
    QString userName() const { return m_userName; }
    QString currentRoom() const { return m_currentRoom; }
    QString roomTopic() const { return m_roomTopic; }
    QString serverEndpoint() const { return QStringLiteral("ws://127.0.0.1:8090/v2/ws"); }
    QString errorMessage() const { return m_errorMessage; }
    QVariantList onlineUsers() const { return m_onlineUsers; }
    QVariantList recentRooms() const { return m_recentRooms; }
    QVariantList roles() const { return m_roles; }
    QAbstractItemModel *messages() const;

    Q_INVOKABLE bool joinRoom(const QString &name, const QString &room);
    Q_INVOKABLE void leaveRoom();
    Q_INVOKABLE void reconnect();
    Q_INVOKABLE bool sendMessage(const QString &text, const QString &roleId);
    Q_INVOKABLE QString saveRole(const QString &roleId,
                                 const QString &name,
                                 const QString &avatar,
                                 const QString &color,
                                 const QString &prompt);
    Q_INVOKABLE void deleteRole(const QString &roleId);
    Q_INVOKABLE void clearError();
    Q_INVOKABLE void clearMessages();
    Q_INVOKABLE void copyToClipboard(const QString &text);
    Q_INVOKABLE void applyPreviewPreset(const QString &preset);

signals:
    void inRoomChanged();
    void connectionStateChanged();
    void aiReadyChanged();
    void aiThinkingChanged();
    void userNameChanged();
    void currentRoomChanged();
    void errorMessageChanged();
    void onlineUsersChanged();
    void recentRoomsChanged();
    void rolesChanged();

private:
    void loadDefaultRoles();
    void populateRoomData(const QString &roomName);
    void rebuildOnlineUsers();
    void updateRecentRooms(const QString &activeRoom);
    QVariantMap findRoleById(const QString &roleId) const;

    bool m_inRoom = true;
    QString m_connectionState = QStringLiteral("connected");
    bool m_aiReady = true;
    bool m_aiThinking = false;
    QString m_aiThinkingRole;
    QString m_userName = QStringLiteral("周浩东");
    QString m_currentRoom = QStringLiteral("cpp-backend");
    QString m_roomTopic = QStringLiteral("Drogon WebSocket 广播与并发架构讨论");
    QString m_errorMessage;

    QVariantList m_onlineUsers;
    QVariantList m_recentRooms;
    QVariantList m_roles;

    PreviewMessageModel *m_messages = nullptr;
    QTimer m_aiTimer;
    QTimer m_connectTimer;
    int m_nextId = 100;
};
