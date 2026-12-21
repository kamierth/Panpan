#include "messagemodel.h"

MessageModel::MessageModel(QObject *parent)
    : QAbstractListModel(parent)
{
}

int MessageModel::rowCount(const QModelIndex &parent) const
{
    if (parent.isValid())
        return 0;
    return m_messages.size();
}

QVariant MessageModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= m_messages.size())
        return {};

    const Message &message = m_messages.at(index.row());
    switch (role) {
    case MsgNameRole:
        return message.name;
    case MsgTextRole:
        return message.text;
    case MsgKindRole:
        return message.kind;
    case MsgRoleRole:
        return message.role;
    case MsgTimeRole:
        return message.time;
    default:
        return {};
    }
}

QHash<int, QByteArray> MessageModel::roleNames() const
{
    QHash<int, QByteArray> names;
    names[MsgNameRole] = "msgName";
    names[MsgTextRole] = "msgText";
    names[MsgKindRole] = "msgKind";
    names[MsgRoleRole] = "msgRole";
    names[MsgTimeRole] = "msgTime";
    return names;
}

void MessageModel::addMessage(const QString &name, const QString &text,
                              const QString &kind, const QString &role,
                              const QString &time)
{
    const int overflow = m_messages.size() + 1 - kMaxMessages;
    if (overflow > 0) {
        beginRemoveRows(QModelIndex(), 0, overflow - 1);
        m_messages.remove(0, overflow);
        endRemoveRows();
    }

    const int row = m_messages.size();
    beginInsertRows(QModelIndex(), row, row);
    m_messages.append(Message{name, text, kind, role, time});
    endInsertRows();
}

void MessageModel::clear()
{
    beginResetModel();
    m_messages.clear();
    endResetModel();
}
