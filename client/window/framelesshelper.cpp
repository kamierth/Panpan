#include "framelesshelper.h"

#ifdef Q_OS_WIN
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <dwmapi.h>
#endif

FramelessWindowHelper::FramelessWindowHelper(QObject *parent)
    : QObject(parent)
{
}

void FramelessWindowHelper::attach(QQuickWindow *window)
{
    if (!window)
        return;

    updateCornerPreference(window, window->visibility() == QWindow::Maximized);

    connect(window, &QWindow::visibilityChanged, this, [this, window](QWindow::Visibility vis) {
        updateCornerPreference(window, vis == QWindow::Maximized);
    });
}

void FramelessWindowHelper::updateCornerPreference(QQuickWindow *window, bool maximized)
{
    if (!window)
        return;

#ifdef Q_OS_WIN
    HWND hwnd = reinterpret_cast<HWND>(window->winId());
    if (!hwnd)
        return;

    // DWMWA_WINDOW_CORNER_PREFERENCE = 33; DWMWCP_DONOTROUND = 1, DWMWCP_ROUND = 2
    const DWORD kCornerAttr = 33;
    const int pref = maximized ? 1 : 2;
    DwmSetWindowAttribute(hwnd, kCornerAttr, &pref, sizeof(pref));
#else
    Q_UNUSED(maximized);
#endif
}
