#pragma once

#include <QObject>
#include <QQuickWindow>

class FramelessWindowHelper : public QObject
{
    Q_OBJECT

public:
    explicit FramelessWindowHelper(QObject *parent = nullptr);

    Q_INVOKABLE void attach(QQuickWindow *window);
    Q_INVOKABLE void updateCornerPreference(QQuickWindow *window, bool maximized);
};
