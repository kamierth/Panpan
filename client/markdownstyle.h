#pragma once

#include <QQuickTextDocument>
#include <QTextBlock>
#include <QTextCursor>
#include <QTextDocument>

// Qt's Markdown reader sets an explicit blue foreground on links, overriding
// the palette. Change only anchor fragments, leaving text and selection intact.
class MarkdownStyle : public QObject {
    Q_OBJECT
public:
    Q_INVOKABLE void tintLinks(QQuickTextDocument *view, const QColor &color) {
        auto *doc = view ? view->textDocument() : nullptr;
        if (!doc) return;
        QList<QTextCursor> spans;
        for (auto block = doc->begin(); block.isValid(); block = block.next()) {
            for (auto it = block.begin(); !it.atEnd(); ++it) {
                auto fragment = it.fragment();
                auto format = fragment.charFormat();
                if (!format.isAnchor() || format.foreground().color() == color) continue;
                QTextCursor span(doc);
                span.setPosition(fragment.position());
                span.setPosition(fragment.position()+fragment.length(), QTextCursor::KeepAnchor);
                spans.append(span);
            }
        }
        QTextCharFormat style;
        style.setForeground(color);
        for (auto &span : spans) span.mergeCharFormat(style);
    }
};
