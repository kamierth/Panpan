#pragma once

#include <QAbstractListModel>
#include <QHash>
#include <QByteArray>
#include <QVector>
#include <QString>

class MessageModel : public QAbstractListModel
{
    Q_OBJECT

public:
    enum Roles {
        MsgNameRole = Qt::UserRole + 1,
        MsgTextRole,
        MsgKindRole,
        MsgRoleRole,
        MsgTimeRole
    };

    explicit MessageModel(QObject *parent = nullptr);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    void addMessage(const QString &name, const QString &text,
                    const QString &kind, const QString &role,
                    const QString &time);
    void clear();

private:
    struct Message {
        QString name;
        QString text;
        QString kind;
        QString role;
        QString time;
    };

    static constexpr int kMaxMessages = 500;

    QVector<Message> m_messages;
};
