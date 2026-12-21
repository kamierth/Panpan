#include "previewmessagemodel.h"

#include <QVariantMap>

PreviewMessageModel::PreviewMessageModel(QObject *parent)
    : QAbstractListModel(parent)
{
}

int PreviewMessageModel::rowCount(const QModelIndex &parent) const
{
    if (parent.isValid())
        return 0;
    return m_entries.size();
}

bool PreviewMessageModel::canGroup(int upperIdx, int lowerIdx) const
{
    if (upperIdx < 0 || lowerIdx < 0 || upperIdx >= m_entries.size() || lowerIdx >= m_entries.size())
        return false;

    const Entry &a = m_entries.at(upperIdx);
    const Entry &b = m_entries.at(lowerIdx);

    if (a.kind == QLatin1String("system") || a.kind == QLatin1String("time")
        || b.kind == QLatin1String("system") || b.kind == QLatin1String("time"))
        return false;

    // AI responses stand alone as structured blocks
    if (a.kind == QLatin1String("ai") || b.kind == QLatin1String("ai"))
        return false;

    if (a.isOwn != b.isOwn)
        return false;

    if (a.senderName != b.senderName)
        return false;

    // Keep @AI question distinct if target role differs
    if (a.targetRole != b.targetRole)
        return false;

    if (qAbs(b.epochMinutes - a.epochMinutes) > 3)
        return false;

    return true;
}

QVariant PreviewMessageModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= m_entries.size())
        return QVariant();

    const int row = index.row();
    const Entry &e = m_entries.at(row);

    switch (role) {
    case MsgIdRole:
        return e.id;
    case SenderNameRole:
        return e.senderName;
    case SenderAvatarRole:
        return e.senderAvatar;
    case SenderColorRole:
        return e.senderColor;
    case KindRole:
        return e.kind;
    case TargetRoleRole:
        return e.targetRole;
    case TimestampRole:
        return e.timestamp;
    case RawTextRole:
        return e.rawText;
    case SegmentsRole:
        return e.segments;
    case IsOwnRole:
        return e.isOwn;
    case GroupedWithPrevRole:
        return canGroup(row - 1, row);
    case GroupedWithNextRole:
        return canGroup(row, row + 1);
    default:
        return QVariant();
    }
}

QHash<int, QByteArray> PreviewMessageModel::roleNames() const
{
    return {
        {MsgIdRole, "msgId"},
        {SenderNameRole, "senderName"},
        {SenderAvatarRole, "senderAvatar"},
        {SenderColorRole, "senderColor"},
        {KindRole, "msgKind"},
        {TargetRoleRole, "targetRole"},
        {TimestampRole, "msgTime"},
        {RawTextRole, "rawText"},
        {SegmentsRole, "segments"},
        {IsOwnRole, "isOwn"},
        {GroupedWithPrevRole, "groupedWithPrev"},
        {GroupedWithNextRole, "groupedWithNext"}
    };
}

void PreviewMessageModel::clear()
{
    if (m_entries.isEmpty())
        return;
    beginResetModel();
    m_entries.clear();
    endResetModel();
    emit countChanged();
}

void PreviewMessageModel::setEntries(const QVector<Entry> &entries)
{
    beginResetModel();
    m_entries = entries;
    endResetModel();
    emit countChanged();
}

void PreviewMessageModel::appendEntry(const Entry &entry)
{
    const int newRow = m_entries.size();
    beginInsertRows(QModelIndex(), newRow, newRow);
    m_entries.append(entry);
    endInsertRows();
    emit countChanged();

    if (newRow > 0) {
        const QModelIndex prevIdx = index(newRow - 1, 0);
        emit dataChanged(prevIdx, prevIdx, {GroupedWithNextRole});
    }
}

QVariantList PreviewMessageModel::parseSegments(const QString &rawText)
{
    QVariantList result;
    int pos = 0;
    const int len = rawText.size();

    while (pos < len) {
        const int fenceStart = rawText.indexOf(QLatin1String("```"), pos);
        if (fenceStart < 0) {
            const QString tail = rawText.mid(pos).trimmed();
            if (!tail.isEmpty() || result.isEmpty()) {
                QVariantMap seg;
                seg.insert(QStringLiteral("type"), QStringLiteral("text"));
                seg.insert(QStringLiteral("content"), result.isEmpty() ? rawText.trimmed() : tail);
                seg.insert(QStringLiteral("lang"), QString());
                result.append(seg);
            }
            break;
        }

        if (fenceStart > pos) {
            const QString before = rawText.mid(pos, fenceStart - pos).trimmed();
            if (!before.isEmpty()) {
                QVariantMap seg;
                seg.insert(QStringLiteral("type"), QStringLiteral("text"));
                seg.insert(QStringLiteral("content"), before);
                seg.insert(QStringLiteral("lang"), QString());
                result.append(seg);
            }
        }

        const int firstNewline = rawText.indexOf(QLatin1Char('\n'), fenceStart + 3);
        int fenceEnd = -1;
        QString lang;
        int codeStart = fenceStart + 3;

        if (firstNewline >= 0) {
            const int maybeInlineClose = rawText.indexOf(QLatin1String("```"), fenceStart + 3);
            if (maybeInlineClose >= 0 && maybeInlineClose < firstNewline) {
                fenceEnd = maybeInlineClose;
            } else {
                lang = rawText.mid(fenceStart + 3, firstNewline - (fenceStart + 3)).trimmed();
                codeStart = firstNewline + 1;
                fenceEnd = rawText.indexOf(QLatin1String("```"), codeStart);
            }
        } else {
            fenceEnd = rawText.indexOf(QLatin1String("```"), fenceStart + 3);
        }

        if (fenceEnd < 0) {
            // Unclosed code fence: treat rest as code
            QString code = rawText.mid(codeStart);
            while (code.endsWith(QLatin1Char('\n')) || code.endsWith(QLatin1Char('\r')))
                code.chop(1);
            QVariantMap seg;
            seg.insert(QStringLiteral("type"), QStringLiteral("code"));
            seg.insert(QStringLiteral("content"), code);
            seg.insert(QStringLiteral("lang"), lang.isEmpty() ? QStringLiteral("Code") : lang);
            result.append(seg);
            break;
        } else {
            QString code = rawText.mid(codeStart, fenceEnd - codeStart);
            while (code.endsWith(QLatin1Char('\n')) || code.endsWith(QLatin1Char('\r')))
                code.chop(1);
            QVariantMap seg;
            seg.insert(QStringLiteral("type"), QStringLiteral("code"));
            seg.insert(QStringLiteral("content"), code);
            seg.insert(QStringLiteral("lang"), lang.isEmpty() ? QStringLiteral("Code") : lang);
            result.append(seg);
            pos = fenceEnd + 3;
        }
    }

    if (result.isEmpty()) {
        QVariantMap seg;
        seg.insert(QStringLiteral("type"), QStringLiteral("text"));
        seg.insert(QStringLiteral("content"), rawText);
        seg.insert(QStringLiteral("lang"), QString());
        result.append(seg);
    }

    return result;
}
