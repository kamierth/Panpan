#pragma once

#include <QAbstractListModel>
#include <QVariantList>
#include <QVector>
#include <QString>

class PreviewMessageModel : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)

public:
    enum Roles {
        MsgIdRole = Qt::UserRole + 1,
        SenderNameRole,
        SenderAvatarRole,
        SenderColorRole,
        KindRole,          // "human" | "question" | "ai" | "system" | "time"
        TargetRoleRole,    // AI role name when kind == "question"
        TimestampRole,
        RawTextRole,
        SegmentsRole,      // QVariantList of { type: "text"|"code", content, lang }
        IsOwnRole,
        GroupedWithPrevRole,
        GroupedWithNextRole
    };

    struct Entry {
        QString id;
        QString senderName;
        QString senderAvatar;
        QString senderColor;
        QString kind;
        QString targetRole;
        QString timestamp;
        QString rawText;
        QVariantList segments;
        bool isOwn = false;
        qint64 epochMinutes = 0;
    };

    explicit PreviewMessageModel(QObject *parent = nullptr);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role = Qt::DisplayRole) const override;
    QHash<int, QByteArray> roleNames() const override;

    void clear();
    void setEntries(const QVector<Entry> &entries);
    void appendEntry(const Entry &entry);

    static QVariantList parseSegments(const QString &rawText);

signals:
    void countChanged();

private:
    bool canGroup(int upperIdx, int lowerIdx) const;

    QVector<Entry> m_entries;
};
