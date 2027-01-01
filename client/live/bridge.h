#pragma once

// RelayChat V3 文件桥接层（client/live）。
// 依赖：Qt 6.12 模块 Core + Network（WebSockets）+ Gui（图像缩略）。QWebSocket 连接 wss://127.0.0.1:8090/v2/ws。
// 职责：账号协议原始帧透传（frame 信号）+ 文件协议（beginFile/partFile/finishFile/readFile）逐块收发。
// 边界：不接入现有 UI、不改 CMake、不保存密码；下载只落盘、绝不自动执行。网络往返全异步，不阻塞 UI 线程。

#include <QObject>
#include <QHash>
#include <QString>
#include <QUrl>
#include <QVariant>
#include <QVariantMap>
#include <QJsonObject>
#include <QByteArray>
#include <QSharedPointer>
#include <QTemporaryDir>
#include <QCache>

class QWebSocket;
class QImage;

namespace relay {

class Bridge : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool connected READ connected NOTIFY connectedChanged)

public:
    explicit Bridge(QObject *parent = nullptr);
    ~Bridge() override;

    bool connected() const { return m_connected; }

    // 连接生命周期：open() 连接本机 wss://127.0.0.1:8090/v2/ws，close() 断开。
    Q_INVOKABLE void open();
    Q_INVOKABLE void close();

    // 发送账号协议请求 {id,op,...args}，id 自动递增并返回；响应经 frame 信号传出。
    Q_INVOKABLE QString request(QString op, QVariantMap args);

    // 文件协议：有界并行分块，每块原始 24576 字节，上传 Base64，下载优先二进制。
    Q_INVOKABLE bool upload(QUrl url, QString kind, QString target, bool image, QString nonce = QString());
    Q_INVOKABLE void download(QVariantMap file, QUrl dest);

    // 本地图像处理。
    Q_INVOKABLE QString avatar(QUrl url);       // 转小图 JPEG data URL，≤16000 字符
    Q_INVOKABLE QString thumbnail(QVariantMap file);
    Q_INVOKABLE void preview(QVariantMap file); // 下载到临时目录、校验为图片后发 previewReady

    // 剪贴板图片（截图优先）：读取剪贴板中的图片并写入系统安全临时目录，返回 {url,name}；
    // 无图片/图片无效返回空 map。调用方先预览、确认后才上传发送，绝不自动发送。
    Q_INVOKABLE QVariantMap clipboardImage();
    Q_INVOKABLE bool clipboardHasImage(); // 剪贴板是否含图片（无副作用，供右键粘贴菜单判断可用性）

signals:
    void connectedChanged();
    void frame(QVariantMap msg);      // 收到的所有「非文件协议」原始帧
    void problem(QString text);       // 错误/异常，中文可显示
    void progress(QString text);      // 进度提示
    void thumbnailReady(QString fid, QString source);
    void previewReady(QUrl url);      // 预览图片已就绪（本地临时文件）
    void fileUploaded(QString fid, QString name, bool image, QString kind, QString target);

private slots:
    void onConnected();
    void onDisconnected();
    void onTextMessageReceived(const QString &text);
    void onSocketError();

private:
    enum class FileJobKind { Upload, Download, Preview, Thumbnail };

    struct FileJob
    {
        FileJobKind jobType = FileJobKind::Upload;

        // upload
        QString target;
        QString kind;         // 目标类型："dm" 或 "group"
        QString name;
        bool image = false;
        QByteArray data;      // 待上传完整内容（≤8 MiB）
        qint64 total = 0;
        int nextIndex = 0;    // 下一块序号（上传为待发送序号，下载为待请求序号）
        QHash<QString,int> inFlight;
        qint64 received = 0;
        QString nonce;
        QString fid;

        // download / preview
        QByteArray acc;       // 已接收内容
        qint64 expected = 0;  // 目标大小（message.file.size，0 表示未知）
        QString destPath;     // download 的目标路径
    };

    QString nextId();
    bool requireConnected();
    QString sendFileRequest(const QString &op, const QJsonObject &params,
                            const QSharedPointer<FileJob> &job);
    void routeFrame(const QVariantMap &msg);
    void handleFileResponse(const QSharedPointer<FileJob> &job, const QVariantMap &msg, QByteArray block = {});
    void fillWindow(const QSharedPointer<FileJob> &job);
    void sendPart(const QSharedPointer<FileJob> &job);
    void requestNextBlock(const QSharedPointer<FileJob> &job);
    void finishDownload(const QSharedPointer<FileJob> &job);

    QString encodeJpegDataUrl(const QImage &image, int quality);

    void setConnected(bool value);
    void cleanupSocket();

    static bool isFileOp(const QString &op);
    static QString localPath(const QUrl &url);

    QWebSocket *m_socket = nullptr;
    bool m_connected = false;
    bool m_manualClose = false;
    quint64 m_seq = 0;
    QHash<QString, QSharedPointer<FileJob>> m_jobs; // 请求 id -> 文件作业
    QCache<QString, QString> m_thumbnails{128};
    QTemporaryDir m_pasteDir;

};

} // namespace relay
