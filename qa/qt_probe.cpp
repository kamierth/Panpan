#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QTimer>
#include <QTemporaryDir>
#include <QSettings>
#include <QFontDatabase>
#include "chatclient.h"
#include "messagemodel.h"

int main(int argc,char**argv) {
    QGuiApplication app(argc,argv);
    if (app.platformName()=="offscreen")
        QFontDatabase::addApplicationFont("C:/Windows/Fonts/msyh.ttc");
    QTemporaryDir settings;
    if (!settings.isValid() || argc!=2) return 2;
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat,QSettings::UserScope,settings.path());
    app.setOrganizationName("RelayChatQA");
    app.setApplicationName("RelayChatQA");
    QQuickStyle::setStyle("Basic");
    ChatClient client;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty("chat",&client);
    engine.load(QUrl("qrc:/Main.qml"));
    if(engine.rootObjects().isEmpty()) return 3;
    auto *win=qobject_cast<QQuickWindow*>(engine.rootObjects().first());
    if (!win) return 4;
    auto capture=[win](QString path){win->grabWindow().save(path);};
    QTimer::singleShot(600,[&]{
        capture("join.png");
        auto *name=win->findChild<QObject*>("nicknameInput");
        auto *room=win->findChild<QObject*>("roomInput");
        if(!name || !room){app.exit(6);return;}
        name->setProperty("text","Desktop");
        room->setProperty("text",QString::fromLocal8Bit(argv[1]));
        QMetaObject::invokeMethod(win->findChild<QObject*>("joinButton"),"click");
    });
    bool replied=false;
    QTimer poll;
    QObject::connect(&poll,&QTimer::timeout,[&]{
        auto *m=client.messages();
        for(int i=0;i<m->rowCount();++i){
            auto text=m->data(m->index(i,0),MessageModel::MsgTextRole).toString();
            if(text=="Web to Qt" && !replied){
                auto *box=win->findChild<QObject*>("messageInput");
                if(!box){app.exit(7);return;}
                box->setProperty("text","Qt to Web");
                replied=QMetaObject::invokeMethod(win->findChild<QObject*>("sendButton"),"click");
            }
            if(text=="OK from Edge" && replied){
                poll.stop();
                QTimer::singleShot(700,[&]{capture("room.png");app.quit();});
                return;
            }
        }
    });
    poll.start(100);
    QTimer::singleShot(30000,[]{QCoreApplication::exit(5);});
    return app.exec();
}
