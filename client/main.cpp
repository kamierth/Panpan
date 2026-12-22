#include <QFontDatabase>
#include "live/bridge.h"
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QCoreApplication>
#include <QCommandLineParser>
#include <QMetaObject>
#include <QTimer>
#include <QDir>
#include <QImage>
#include <QIcon>
#include <QUrl>

#include "chatclient.h"
#include "window/framelesshelper.h"
#include "mock/mockchatbackend.h"

int main(int argc, char *argv[])
{
    QGuiApplication::setHighDpiScaleFactorRoundingPolicy(
        Qt::HighDpiScaleFactorRoundingPolicy::PassThrough);

    QGuiApplication app(argc, argv);
    QIcon appIcon(QStringLiteral(":/ui/assets/brand/RelayChat.ico"));
    if (appIcon.isNull()) appIcon = QIcon(QStringLiteral(":/ui/assets/brand/icon.png"));
    app.setWindowIcon(appIcon);
    app.setApplicationDisplayName(QStringLiteral("Panpan"));
    if (app.platformName() == "offscreen")
        QFontDatabase::addApplicationFont("C:/Windows/Fonts/msyh.ttc");

    QCoreApplication::setOrganizationName(QStringLiteral("RelayChat"));
    QCoreApplication::setApplicationName(QStringLiteral("RelayChat"));

    QQuickStyle::setStyle(QStringLiteral("Basic"));

    QCommandLineParser parser;
    QCommandLineOption legacyOpt(QStringLiteral("legacy"),
                                 QStringLiteral("Launch legacy WebSocket UI instead of Fluent UI Preview."));
    QCommandLineOption captureOpt(QStringLiteral("capture-screens"),
                                  QStringLiteral("Capture all UI states to directory for visual QA and exit."),
                                  QStringLiteral("dir"));
    parser.addOption(legacyOpt);
    parser.addOption(captureOpt);
    parser.addOption(QCommandLineOption("demo","Offline preview"));
    parser.process(app);

    ChatClient legacyClient;
    MockChatBackend mockBackend;
    FramelessWindowHelper framelessHelper;

    relay::Bridge bridge;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty("wire",&bridge);
    engine.rootContext()->setContextProperty("demoMode",parser.isSet(captureOpt) || app.arguments().contains("--demo"));
    engine.rootContext()->setContextProperty(QStringLiteral("chat"), &legacyClient);
    engine.rootContext()->setContextProperty(QStringLiteral("mockBackend"), &mockBackend);
    engine.rootContext()->setContextProperty(QStringLiteral("framelessHelper"), &framelessHelper);

    QObject::connect(
        &engine, &QQmlApplicationEngine::objectCreationFailed, &app,
        []() { QCoreApplication::exit(-1); }, Qt::QueuedConnection);

    const QUrl entryUrl = parser.isSet(legacyOpt)
                          ? QUrl(QStringLiteral("qrc:/Main.qml"))
                          : QUrl(QStringLiteral("qrc:/ui/Main.qml"));
    engine.load(entryUrl);

    if (engine.rootObjects().isEmpty())
        return -1;

    const QString captureDir = parser.value(captureOpt);
    if (!captureDir.isEmpty() && !parser.isSet(legacyOpt)) {
        auto *win = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
        if (!win)
            return -1;

        QDir().mkpath(captureDir);

        struct CaptureCase {
            QString stateKey;
            QString fileName;
        };

        const QList<CaptureCase> cases = {
            {QStringLiteral("config"),QStringLiteral("14_model.png")},
            {QStringLiteral("bot"),QStringLiteral("15_bot.png")},
            {QStringLiteral("menu"),QStringLiteral("16_menu.png")},
            {QStringLiteral("account"),QStringLiteral("17_account.png")},
            {QStringLiteral("chat_main"),             QStringLiteral("01_chat_main.png")},
            {QStringLiteral("join_view"),             QStringLiteral("02_join_view.png")},
            {QStringLiteral("sidebar_roles"),         QStringLiteral("03_sidebar_ai_roles.png")},
            {QStringLiteral("role_manager"),          QStringLiteral("04_role_manager.png")},
            {QStringLiteral("ai_thinking"),           QStringLiteral("05_ai_thinking.png")},
            {QStringLiteral("disconnected_thinking"), QStringLiteral("06_disconnected.png")},
            {QStringLiteral("empty_room"),            QStringLiteral("07_empty_room.png")},
            {QStringLiteral("dark_chat"),             QStringLiteral("08_dark_theme_chat.png")},
            {QStringLiteral("dark_settings"),         QStringLiteral("09_settings_dialog.png")},
            {QStringLiteral("mention_popup"),         QStringLiteral("10_mention_popup.png")},
            {QStringLiteral("profile"),QStringLiteral("11_profile.png")},
            {QStringLiteral("group_info"),QStringLiteral("12_group.png")},
            {QStringLiteral("private_chat"),QStringLiteral("13_private.png")}
        };

        int step = 0;
        auto *timer = new QTimer(&app);
        timer->setInterval(360);
        QObject::connect(timer, &QTimer::timeout, &app, [win, cases, captureDir, timer, &step, &app]() mutable {
            const int idx = step / 2;
            if (idx >= cases.size()) {
                timer->stop();
                app.quit();
                return;
            }
            const CaptureCase &c = cases[idx];
            if (step % 2 == 0) {
                QMetaObject::invokeMethod(win, "setReviewState",
                                          Q_ARG(QVariant, QVariant::fromValue(c.stateKey)));
                win->requestUpdate();
            } else {
                const QImage shot = win->grabWindow();
                shot.save(QDir(captureDir).filePath(c.fileName));
            }
            ++step;
        });
        timer->start();
    }

    return app.exec();
}


