#pragma once
#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#include <iphlpapi.h>
#include <QTcpServer>
#include <QTcpSocket>
#include <QNetworkProxy>
#include <QWebSocket>
#include <QUrl>

namespace relay {
// Choose an up hardware adapter with an IPv4 default route, ignoring TUNs.
inline unsigned physicalRoute()
{
    PMIB_IPFORWARD_TABLE2 routes = nullptr;
    if (GetIpForwardTable2(AF_INET, &routes) != NO_ERROR) return 0;
    unsigned index = 0;
    quint64 best = ~quint64(0);
    for (ULONG i = 0; i < routes->NumEntries; ++i) {
        const auto &route = routes->Table[i];
        if (route.DestinationPrefix.PrefixLength != 0) continue;
        MIB_IF_ROW2 nic{};
        nic.InterfaceLuid = route.InterfaceLuid;
        if (GetIfEntry2(&nic) || nic.OperStatus != IfOperStatusUp ||
            !nic.InterfaceAndOperStatusFlags.HardwareInterface) continue;
        MIB_IPINTERFACE_ROW ip{};
        ip.Family = AF_INET;
        ip.InterfaceLuid = route.InterfaceLuid;
        if (GetIpInterfaceEntry(&ip)) continue;
        const auto cost = quint64(ip.Metric) + route.Metric;
        if (cost < best) {
            best = cost;
            index = route.InterfaceIndex;
        }
    }
    FreeMibTable(routes);
    return index;
}

// QWebSocket has no bind API. A one-use loopback CONNECT endpoint relays
// encrypted bytes to one fixed destination. TLS stays inside QWebSocket.
inline bool usePhysicalRoute(QWebSocket *ws, const QUrl &url)
{
    const auto index = physicalRoute();
    const QHostAddress host(url.host());
    if (!index || host.protocol() != QAbstractSocket::IPv4Protocol) return false;
    auto *listener = new QTcpServer(ws);
    listener->setProxy(QNetworkProxy::NoProxy);
    if (!listener->listen(QHostAddress::LocalHost, 0)) return false;
    auto *remote = new QTcpSocket(listener);
    remote->setProxy(QNetworkProxy::NoProxy);
    if (!remote->bind(QHostAddress::AnyIPv4, 0)) return false;
    const auto adapter = htonl(index);
    if (setsockopt(SOCKET(remote->socketDescriptor()), IPPROTO_IP, IP_UNICAST_IF,
                   reinterpret_cast<const char*>(&adapter), sizeof(adapter))) return false;
    ws->setProxy(QNetworkProxy(QNetworkProxy::HttpProxy, "127.0.0.1", listener->serverPort()));
    QObject::connect(listener, &QTcpServer::newConnection, listener, [=] {
        auto *local = listener->nextPendingConnection();
        listener->close();
        if (!local) return;
        local->setSocketOption(QAbstractSocket::LowDelayOption,1);
        local->setReadBufferSize(16384);
        QObject::connect(remote, &QTcpSocket::errorOccurred, local, [local]{local->abort();});
        QObject::connect(remote, &QTcpSocket::disconnected, local, &QTcpSocket::disconnectFromHost);
        QObject::connect(local, &QTcpSocket::disconnected, remote, &QTcpSocket::abort);
        QObject::connect(local, &QTcpSocket::readyRead, local, [=]{
            if (remote->state()!=QAbstractSocket::BoundState) return;
            const auto header=local->peek(16384);
            const auto end=header.indexOf("\r\n\r\n");
            if (end<0) {
                if (header.size()>=16384) local->abort();
                return;
            }
            const auto dest=url.host().toLatin1()+":"+QByteArray::number(url.port(443));
            if (!header.startsWith("CONNECT "+dest+" HTTP/1.")) {local->abort();return;}
            local->read(end+4);
            remote->connectToHost(host,url.port(443));
        });
        QObject::connect(remote, &QTcpSocket::connected, local, [=]{
            remote->setSocketOption(QAbstractSocket::LowDelayOption,1);
            local->write("HTTP/1.1 200 Connection Established\r\n\r\n");
            auto relayBytes=[](QTcpSocket *in,QTcpSocket *out) {
                in->setReadBufferSize(262144);
                auto pump=[=]{
                    const auto space=262144-out->bytesToWrite();
                    if(space>0 && in->bytesAvailable()>0) out->write(in->read(space));
                };
                QObject::connect(in,&QTcpSocket::readyRead,out,pump);
                QObject::connect(out,&QTcpSocket::bytesWritten,in,pump);
                pump();
            };
            relayBytes(local,remote);
            relayBytes(remote,local);
        });
    });
    return true;
}
}
#endif
