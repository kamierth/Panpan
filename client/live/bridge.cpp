#include "cloudroute.h"
#include "bridge.h"
#include <algorithm>

#include <QWebSocket>
#include <QNetworkRequest>
#include <QNetworkProxy>
#include <QAbstractSocket>
#include <QWebSocketProtocol>
#include <QJsonDocument>
#include <QJsonValue>
#include <QIODevice>
#include <QImage>
#include <QImageReader>
#include <QBuffer>
#include <QFile>
#include <QFileInfo>
#include <QSaveFile>
#include <QStandardPaths>
#include <QDateTime>
#include <QTimer>
#include <QCoreApplication>
#include <QSslConfiguration>
#include <QSslCertificate>
#include <QGuiApplication>
#include <QClipboard>
#include <QUuid>
#include <QMimeData>

namespace relay {

namespace {
const QString kServerUrl = QStringLiteral("wss://127.0.0.1:8090/v2/ws");
constexpr int kPartBytes = 24576;                 // 每块原始字节数
constexpr qint64 kMinFileSize = 1;
constexpr qint64 kMaxFileSize = 8 * 1024 * 1024;  // 8 MiB
constexpr int kAvatarLimit = 16000;               // data URL 字符上限
constexpr int kAvatarMaxDim = 96;                 // 头像缩略最大边长
constexpr int kAvatarQuality = 80;                // 起始 JPEG 质量
}

Bridge::Bridge(QObject *parent)
    : QObject(parent)
{
}

Bridge::~Bridge()
{
    cleanupSocket();
}

// ---- 连接生命周期 ----

void Bridge::open()
{
    if (m_socket) {
        const QAbstractSocket::SocketState state = m_socket->state();
        if (state == QAbstractSocket::ClosingState) {
            cleanupSocket();
        } else if (state == QAbstractSocket::ConnectingState
                   || state == QAbstractSocket::ConnectedState
                   || state == QAbstractSocket::HostLookupState) {
            return;
        }
    }

    cleanupSocket();
    m_manualClose = false;

    const bool cloud = QCoreApplication::arguments().contains("--cloud");
    const auto dir = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + "/PanpanCloud/";
    QNetworkRequest request{QUrl(kServerUrl)};
    if (cloud) {
        QFile endpoint(dir + "endpoint");
        QFile access(dir + "access");
        if (!endpoint.open(QIODevice::ReadOnly) || !access.open(QIODevice::ReadOnly)) {
            emit problem(QStringLiteral("缺少云端测试配置"));
            return;
        }
        const QUrl url(QString::fromUtf8(endpoint.readAll().trimmed()), QUrl::StrictMode);
        const auto token = access.readAll().trimmed();
        if (!url.isValid() || url.scheme()!="wss" || url.host().isEmpty() ||
            token.size()!=64 || QByteArray::fromHex(token).toHex()!=token) {
            emit problem(QStringLiteral("云端测试配置无效"));
            return;
        }
        request.setUrl(url);
        request.setRawHeader("X-Panpan-Access",token);
    }
    QFile ca(cloud ? dir + "panpan-ca.crt" : QCoreApplication::applicationDirPath() + "/panpan-ca.crt");
    if (!ca.open(QIODevice::ReadOnly)) {
        emit problem(QStringLiteral("缺少 Panpan 服务端证书 panpan-ca.crt"));
        return;
    }
    auto tls = QSslConfiguration::defaultConfiguration();
    tls.setCaCertificates(QSslCertificate::fromData(ca.readAll()));
    tls.setProtocol(QSsl::TlsV1_2OrLater);
    m_socket = new QWebSocket();
    m_socket->setSslConfiguration(tls);
    connect(m_socket, &QWebSocket::connected, this, &Bridge::onConnected);
    connect(m_socket, &QWebSocket::disconnected, this, &Bridge::onDisconnected);
    connect(m_socket, &QWebSocket::textMessageReceived, this, &Bridge::onTextMessageReceived);
    connect(m_socket, &QWebSocket::binaryMessageReceived, this, [this](const QByteArray &frame) {
        if (frame.isEmpty()) return;
        const int n = quint8(frame[0]);
        if (n < 1 || n > 64 || frame.size() <= n + 1) return;
        const auto id = QString::fromUtf8(frame.constData()+1,n);
        const auto job = m_jobs.value(id);
        if (!job || job->jobType == FileJobKind::Upload || !job->inFlight.contains(id)) return;
        m_jobs.remove(id);
        handleFileResponse(job, {{"type","ok"},{"op","readFile"},{"id",id}},frame.mid(n+1));
    });
    connect(m_socket, &QWebSocket::errorOccurred, this, &Bridge::onSocketError);

    emit progress(QStringLiteral("正在连接服务器…"));
    QTimer::singleShot(12000, m_socket, [socket=m_socket] {
        if (socket->state()!=QAbstractSocket::ConnectedState)
            socket->abort();
    });
    if (cloud) {
        m_socket->setProxy(QNetworkProxy::NoProxy);
#ifdef Q_OS_WIN
        if (!usePhysicalRoute(m_socket, request.url()))
            emit problem(QStringLiteral("未找到直连网卡，使用系统路由"));
#endif
    }
    m_socket->open(request);
}

void Bridge::close()
{
    m_manualClose = true;
    if (m_socket && m_socket->state() != QAbstractSocket::UnconnectedState) {
        m_socket->close(QWebSocketProtocol::CloseCodeNormal, QStringLiteral("close"));
    } else {
        m_manualClose = false;
        setConnected(false);
        cleanupSocket();
    }
}

void Bridge::onConnected()
{
    // A stalled WSL connection can remain in ConnectedState indefinitely.
    // Require a pong or application response before the second missed interval.
    auto *socket = m_socket;
    auto *heartbeat = new QTimer(socket);
    auto *deadline = new QTimer(socket);
    deadline->setSingleShot(true);
    connect(socket, &QWebSocket::pong, deadline, &QTimer::stop);
    connect(socket, &QWebSocket::binaryMessageReceived, deadline, &QTimer::stop);
    connect(socket, &QWebSocket::textMessageReceived, deadline, &QTimer::stop);
    connect(heartbeat, &QTimer::timeout, socket, [socket,deadline] {
        if (!deadline->isActive() && socket->state()==QAbstractSocket::ConnectedState) {
            deadline->start(10000);
            socket->ping();
        }
    });
    connect(deadline, &QTimer::timeout, socket, [socket] { socket->abort(); });
    heartbeat->start(5000);
    setConnected(true);
    emit progress(QStringLiteral("已连接服务器"));
}

void Bridge::onDisconnected()
{
    const bool manual = m_manualClose;
    m_manualClose = false;

    setConnected(false);
    const bool hadJobs = !m_jobs.isEmpty();
    m_jobs.clear();
    m_thumbnails.clear();

    if (!manual) {
        if (hadJobs)
            emit problem(QStringLiteral("连接中断，文件传输中止"));
        else
            emit problem(QStringLiteral("连接已断开"));
    }
    cleanupSocket();
}

void Bridge::onSocketError()
{
    if (m_connected || m_manualClose)
        return;
    emit problem(m_socket ? m_socket->errorString() : QStringLiteral("连接失败"));
    cleanupSocket();
}

// ---- 账号协议透传 ----

QString Bridge::request(QString op, QVariantMap args)
{
    if (!requireConnected())
        return QString();

    const QString id = nextId();
    QJsonObject frame;
    frame.insert(QStringLiteral("id"), id);
    frame.insert(QStringLiteral("op"), op);
    for (auto it = args.cbegin(); it != args.cend(); ++it)
        frame.insert(it.key(), QJsonValue::fromVariant(it.value()));

    m_socket->sendTextMessage(QString::fromUtf8(QJsonDocument(frame).toJson(QJsonDocument::Compact)));
    return id;
}

void Bridge::onTextMessageReceived(const QString &text)
{
    QJsonParseError parseError;
    const QJsonDocument doc = QJsonDocument::fromJson(text.toUtf8(), &parseError);
    if (parseError.error != QJsonParseError::NoError || !doc.isObject())
        return;

    routeFrame(doc.object().toVariantMap());
}

void Bridge::routeFrame(const QVariantMap &msg)
{
    const QString id = msg.value(QStringLiteral("id")).toString();
    const QString op = msg.value(QStringLiteral("op")).toString();

    // 文件协议响应：仅内部处理，不外传（finishFile 成功帧在 handleFileResponse 中单独传出）。
    if (!id.isEmpty() && m_jobs.contains(id)) {
        const QSharedPointer<FileJob> job = m_jobs.take(id);
        handleFileResponse(job, msg);
        return;
    }
    if (isFileOp(op))
        return; // 未被跟踪的文件协议帧，直接丢弃

    emit frame(msg);
}

bool Bridge::isFileOp(const QString &op)
{
    return op == QLatin1String("beginFile") || op == QLatin1String("partFile")
        || op == QLatin1String("finishFile") || op == QLatin1String("readFile");
}

// ---- 文件上传 ----

bool Bridge::upload(QUrl url, QString kind, QString target, bool image, QString nonce)
{
    if (!requireConnected())
        return false;
    if (kind != QLatin1String("dm") && kind != QLatin1String("group")) {
        emit problem(QStringLiteral("消息类型需为 dm 或 group"));
        return false;
    }
    if (target.trimmed().isEmpty()) {
        emit problem(QStringLiteral("缺少目标账号或群号"));
        return false;
    }

    const QString path = localPath(url);
    if (path.isEmpty()) {
        emit problem(QStringLiteral("无法读取本地文件"));
        return false;
    }

    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        emit problem(QStringLiteral("无法打开文件"));
        return false;
    }
    const QByteArray data = file.read(kMaxFileSize + 1);
    file.close();

    if (data.size() < kMinFileSize || data.size() > kMaxFileSize) {
        emit problem(QStringLiteral("请选择非空文件，最大 8 MiB"));
        return false;
    }

    QSharedPointer<FileJob> job = QSharedPointer<FileJob>::create();
    job->nonce = nonce;
    job->jobType = FileJobKind::Upload;
    job->target = target.trimmed();
    job->kind = kind;
    job->name = QFileInfo(path).fileName();
    job->image = image;
    job->data = data;
    job->total = data.size();
    job->nextIndex = 0;

    QJsonObject params;
    params.insert(QStringLiteral("kind"), kind);
    params.insert(QStringLiteral("target"), job->target);
    params.insert(QStringLiteral("name"), job->name);
    params.insert(QStringLiteral("size"), static_cast<double>(data.size()));
    params.insert(QStringLiteral("image"), image);

    if (!nonce.isEmpty()) params.insert(QStringLiteral("clientNonce"), nonce);
    sendFileRequest(QStringLiteral("beginFile"), params, job);
    emit progress(QStringLiteral("开始上传 %1（%2 字节）").arg(job->name).arg(data.size()));
    return true;
}

void Bridge::sendPart(const QSharedPointer<FileJob> &job)
{
    const qint64 start = static_cast<qint64>(job->nextIndex) * kPartBytes;
    if (start >= job->data.size())
        return;

    const QByteArray raw = job->data.mid(static_cast<int>(start), kPartBytes);
    QJsonObject params;
    params.insert(QStringLiteral("fid"), job->fid);
    params.insert(QStringLiteral("index"), job->nextIndex);
    params.insert(QStringLiteral("chunk"), QString::fromLatin1(raw.toBase64()));

    job->inFlight.insert(sendFileRequest(QStringLiteral("partFile"), params, job), job->nextIndex);
    emit progress(QStringLiteral("已发送 %1 / %2 字节").arg(start + raw.size()).arg(job->total));
    ++job->nextIndex;
}

// ---- 文件下载 / 预览 ----

void Bridge::download(QVariantMap file, QUrl dest)
{
    if (!requireConnected())
        return;

    const QString fid = file.value(QStringLiteral("fid")).toString();
    if (fid.isEmpty()) {
        emit problem(QStringLiteral("缺少文件编号 fid"));
        return;
    }
    const QString path = localPath(dest);
    if (path.isEmpty()) {
        emit problem(QStringLiteral("目标必须是本地路径"));
        return;
    }

    QSharedPointer<FileJob> job = QSharedPointer<FileJob>::create();
    job->jobType = FileJobKind::Download;
    job->fid = fid;
    job->expected = file.value(QStringLiteral("size")).toLongLong();
    job->nextIndex = 0;
    job->destPath = path;

    emit progress(QStringLiteral("开始下载 %1").arg(file.value(QStringLiteral("name")).toString()));
    fillWindow(job);
}

QString Bridge::thumbnail(QVariantMap file)
{
    const auto fid = file.value("fid").toString();
    if (!m_connected || fid.isEmpty()) return {};
    if (auto cached = m_thumbnails.object(fid)) return *cached;
    for (const auto &existing : std::as_const(m_jobs))
        if (existing->jobType == FileJobKind::Thumbnail && existing->fid == fid) return {};
    auto job = QSharedPointer<FileJob>::create();
    job->jobType = FileJobKind::Thumbnail;
    job->fid = fid;
    job->expected = file.value("size").toLongLong();
    fillWindow(job);
    return {};
}

void Bridge::preview(QVariantMap file)
{
    if (!requireConnected())
        return;

    const QString fid = file.value(QStringLiteral("fid")).toString();
    if (fid.isEmpty()) {
        emit problem(QStringLiteral("缺少文件编号 fid"));
        return;
    }

    QSharedPointer<FileJob> job = QSharedPointer<FileJob>::create();
    job->jobType = FileJobKind::Preview;
    job->fid = fid;
    job->expected = file.value(QStringLiteral("size")).toLongLong();
    job->nextIndex = 0;

    emit progress(QStringLiteral("正在预览…"));
    fillWindow(job);
}

// A bounded window hides network RTT without queueing the whole file.
// Uploads are still submitted in order. A missing size requires serial reads.
void Bridge::fillWindow(const QSharedPointer<FileJob> &job)
{
    const bool upload = job->jobType == FileJobKind::Upload;
    const auto size = upload ? job->total : job->expected;
    if (size <= 0) {
        requestNextBlock(job);
        return;
    }
    const int window = job->jobType == FileJobKind::Thumbnail ? 3 : 8;
    while (job->inFlight.size() < window && qint64(job->nextIndex) * kPartBytes < size) {
        if (upload) sendPart(job);
        else requestNextBlock(job);
    }
}

void Bridge::requestNextBlock(const QSharedPointer<FileJob> &job)
{
    QJsonObject params;
    params.insert(QStringLiteral("fid"), job->fid);
    params.insert(QStringLiteral("index"), job->nextIndex);
    params.insert(QStringLiteral("binary"), true);
    ++job->nextIndex;

    job->inFlight.insert(sendFileRequest(QStringLiteral("readFile"), params, job), job->nextIndex - 1);
}

void Bridge::handleFileResponse(const QSharedPointer<FileJob> &job, const QVariantMap &msg, QByteArray block)
{
    const int index = job->inFlight.take(msg.value("id").toString());
    auto fail = [&](const QString &reason) {
        for (auto id = job->inFlight.cbegin(); id != job->inFlight.cend(); ++id)
            m_jobs.remove(id.key());
        job->inFlight.clear();
        if (job->jobType == FileJobKind::Thumbnail) {
            emit thumbnailReady(job->fid, {});
            return;
        }
        if (!job->nonce.isEmpty())
            emit frame(QVariantMap{{"type","uploadAck"},{"id",job->nonce},{"ok",false}});
        emit problem(reason);
    };
    const QString type = msg.value("type").toString();
    if (type == "error") {
        fail(msg.value("message").toString());
        return;
    }
    if (type != QLatin1String("ok"))
        return;

    const QString op = msg.value(QStringLiteral("op")).toString();
    const QVariantMap data = msg.value(QStringLiteral("data")).toMap();

    if (job->jobType == FileJobKind::Upload) {
        if (op == QLatin1String("beginFile")) {
            job->fid = data.value(QStringLiteral("fid")).toString();
            if (job->fid.isEmpty()) {
                emit problem(QStringLiteral("服务端未返回文件编号"));
                return;
            }
            if (data.value("duplicate").toBool()) {
                emit progress(QStringLiteral("上传完成"));
                emit frame(QVariantMap{{"type","uploadAck"},{"id",job->nonce},{"ok",true},{"fid",job->fid}});
                return;
            }
            fillWindow(job);
        } else if (op == QLatin1String("partFile")) {
            fillWindow(job);
            if (job->inFlight.isEmpty()) {
                QJsonObject params;
                params.insert(QStringLiteral("fid"), job->fid);
                if (!job->nonce.isEmpty()) params.insert(QStringLiteral("clientNonce"), job->nonce);
                sendFileRequest(QStringLiteral("finishFile"), params, job);
                emit progress(QStringLiteral("正在完成上传…"));
            }
        } else if (op == QLatin1String("finishFile")) {
            emit progress(QStringLiteral("上传完成"));
            const auto fid = data.value("fid", job->fid).toString();
            if (!job->nonce.isEmpty())
                emit frame(QVariantMap{{"type","uploadAck"},{"id",job->nonce},{"ok",true},{"fid",fid}});
            emit fileUploaded(fid, job->name, job->image, job->kind, job->target);
            emit frame(msg); // 成功传出 finishFile 帧（data.message 含 file 字段）
        }
        return;
    }

    // Download / Preview
    if (op == QLatin1String("readFile")) {
        if (block.isEmpty()) // Compatibility with JSON-only servers.
            block = QByteArray::fromBase64(data.value("chunk").toString().toLatin1(),
                                           QByteArray::AbortOnBase64DecodingErrors);
        const qint64 offset = qint64(index) * kPartBytes;
        const auto len = block.size();
        if (!len || len > kPartBytes || offset + len > kMaxFileSize ||
            (job->expected > 0 && len != qMin<qint64>(kPartBytes, job->expected - offset))) {
            fail(QStringLiteral("文件分块长度或编码无效"));
            return;
        }
        if (job->acc.size() < offset + len) job->acc.resize(offset + len);
        std::copy_n(block.constData(), len, job->acc.data() + offset);
        job->received += len;
        if (job->jobType != FileJobKind::Thumbnail)
            emit progress(QStringLiteral("已接收 %1 字节").arg(job->received));
        if (job->received == job->expected || (job->expected <= 0 && len < kPartBytes))
            finishDownload(job);
        else
            fillWindow(job);
    }
}

void Bridge::finishDownload(const QSharedPointer<FileJob> &job)
{
    if (job->jobType == FileJobKind::Thumbnail) {
        QBuffer buffer(&job->acc);
        buffer.open(QIODevice::ReadOnly);
        QImageReader reader(&buffer);
        reader.setAutoTransform(true);
        const auto size = reader.size();
        QString src;
        if (size.isValid() && qint64(size.width()) * size.height() <= 40000000 &&
            QList<QByteArray>{"png","jpeg","webp","gif","bmp"}.contains(reader.format())) {
            if (size.width()>520 || size.height()>440)
                reader.setScaledSize(size.scaled(520,440,Qt::KeepAspectRatio));
            QBuffer png;
            png.open(QIODevice::WriteOnly);
            if (reader.read().save(&png,"PNG")) {
                src = "data:image/png;base64," + QString::fromLatin1(png.data().toBase64());
                m_thumbnails.insert(job->fid, new QString(src), 1 + src.size()/131072);
            }
        }
        emit thumbnailReady(job->fid, src);
        return;
    }
    if (job->jobType == FileJobKind::Preview) {
        // 校验为图片
        QBuffer buffer;
        buffer.setData(job->acc);
        buffer.open(QIODevice::ReadOnly);

        QImageReader reader(&buffer);
        reader.setAutoDetectImageFormat(true);
        if (!reader.canRead()) {
            emit problem(QStringLiteral("文件不是可识别的图片"));
            return;
        }
        const QByteArray format = reader.format(); // 如 "png"、"jpeg"
        const QImage image = reader.read();
        if (image.isNull()) {
            emit problem(QStringLiteral("图片已损坏，无法预览"));
            return;
        }

        QString ext = QString::fromLatin1(format).toLower();
        if (ext.isEmpty() || ext == QLatin1String("jpeg"))
            ext = QStringLiteral("jpg");

        const QString dir = QStandardPaths::writableLocation(QStandardPaths::TempLocation);
        const QString path = dir + QStringLiteral("/relaychat_preview_")
                           + QString::number(QDateTime::currentMSecsSinceEpoch())
                           + QStringLiteral(".") + ext;

        QSaveFile out(path);
        if (!out.open(QIODevice::WriteOnly) || out.write(job->acc) != job->acc.size() || !out.commit()) {
            emit problem(QStringLiteral("无法写入预览临时文件"));
            return;
        }
        emit progress(QStringLiteral("预览已就绪"));
        emit previewReady(QUrl::fromLocalFile(path));
        return;
    }

    // Download：QSaveFile 原子保存；只落盘，绝不自动执行/打开。
    QSaveFile out(job->destPath);
    if (!out.open(QIODevice::WriteOnly) || out.write(job->acc) != job->acc.size() || !out.commit()) {
        emit problem(QStringLiteral("无法写入目标文件：") + job->destPath);
        return;
    }
    emit progress(QStringLiteral("下载完成：%1").arg(job->destPath));
}

// ---- 剪贴板图片 ----

static QUrl copiedFile(const QMimeData *mime)
{
    if (!mime) return {};
    const auto urls = mime->urls();
    if (!urls.isEmpty()) return urls.first();
    const QString text = mime->text().trimmed();
    if (text.startsWith("file:///", Qt::CaseInsensitive)) return QUrl(text);
    return {};
}

bool Bridge::clipboardHasImage()
{
    const QClipboard *clip = QGuiApplication::clipboard();
    const QMimeData *mime = clip ? clip->mimeData() : nullptr;
    return mime && (mime->hasImage() || copiedFile(mime).isLocalFile());
}

QVariantMap Bridge::clipboardImage()
{
    QClipboard *clip = QGuiApplication::clipboard();
    const QMimeData *mime = clip ? clip->mimeData() : nullptr;
    const auto url = copiedFile(mime);
    if (url.isLocalFile()) {
        const QFileInfo info(url.toLocalFile());
        if (mime->urls().size()>1 || !url.host().isEmpty() || info.filePath().startsWith("//") ||
            !info.isFile() || info.size()>kMaxFileSize || !QImageReader(info.filePath()).canRead()) {
            emit problem(QStringLiteral("请粘贴一张 8 MiB 以内的本地图片，其他文件请用附件发送"));
            return {{"handled",true}};
        }
        return {{"url",url},{"name",info.fileName()}};
    }
    if (!mime || !mime->hasImage())
        return {};

    const QImage image = clip->image();
    if (image.isNull())
        return {};

    // 每次粘贴独立存放，后一次粘贴不能破坏仍在重试的图片。
    if (!m_pasteDir.isValid()) {
        emit problem(QStringLiteral("无法创建图片缓存目录"));
        return {};
    }
    const QString path = m_pasteDir.filePath(QUuid::createUuid().toString(QUuid::WithoutBraces) + ".png");

    {
        QSaveFile out(path);
        if (!out.open(QIODevice::WriteOnly) || !image.save(&out, "PNG") || !out.commit()) {
            emit problem(QStringLiteral("无法保存剪贴板图片"));
            return {};
        }
    }

    if (QFileInfo(path).size() > kMaxFileSize) {
        QFile::remove(path);
        emit problem(QStringLiteral("图片过大，请粘贴 8 MiB 以内的图片"));
        return {};
    }

    QVariantMap result;
    result.insert(QStringLiteral("url"), QUrl::fromLocalFile(path));
    result.insert(QStringLiteral("name"), QStringLiteral("粘贴图片.png"));
    return result;
}

// ---- 头像缩略 ----

QString Bridge::avatar(QUrl url)
{
    const QString path = localPath(url);
    if (path.isEmpty()) {
        emit problem(QStringLiteral("无法读取头像文件"));
        return QString();
    }

    QImageReader reader(path);
    reader.setAutoTransform(true);
    const QImage image = reader.read();
    if (image.isNull()) {
        emit problem(QStringLiteral("头像文件无法解码"));
        return QString();
    }

    QImage thumb = image;
    if (image.width() > kAvatarMaxDim || image.height() > kAvatarMaxDim)
        thumb = image.scaled(kAvatarMaxDim, kAvatarMaxDim, Qt::KeepAspectRatio, Qt::SmoothTransformation);

    for (int quality = kAvatarQuality; quality >= 40; quality -= 20) {
        const QString dataUrl = encodeJpegDataUrl(thumb, quality);
        if (dataUrl.size() <= kAvatarLimit)
            return dataUrl;
    }
    const QImage tiny = thumb.scaled(32, 32, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    const QString dataUrl = encodeJpegDataUrl(tiny, 60);
    if (dataUrl.size() <= kAvatarLimit)
        return dataUrl;

    emit problem(QStringLiteral("头像压缩后仍超过限制"));
    return QString();
}

QString Bridge::encodeJpegDataUrl(const QImage &image, int quality)
{
    QByteArray bytes;
    QBuffer buffer(&bytes);
    buffer.open(QIODevice::WriteOnly);
    image.save(&buffer, "JPEG", quality);
    return QStringLiteral("data:image/jpeg;base64,") + QString::fromLatin1(bytes.toBase64());
}

// ---- 内部工具 ----

QString Bridge::nextId()
{
    return QString::number(++m_seq);
}

bool Bridge::requireConnected()
{
    if (m_connected && m_socket && m_socket->state() == QAbstractSocket::ConnectedState)
        return true;
    emit problem(QStringLiteral("尚未连接服务器"));
    return false;
}

QString Bridge::sendFileRequest(const QString &op, const QJsonObject &params,
                                const QSharedPointer<FileJob> &job)
{
    const QString id = nextId();
    QJsonObject frame;
    frame.insert(QStringLiteral("id"), id);
    frame.insert(QStringLiteral("op"), op);
    for (auto it = params.begin(); it != params.end(); ++it)
        frame.insert(it.key(), it.value());

    m_jobs.insert(id, job);
    m_socket->sendTextMessage(QString::fromUtf8(QJsonDocument(frame).toJson(QJsonDocument::Compact)));
    return id;
}

QString Bridge::localPath(const QUrl &url)
{
    if (url.isLocalFile())
        return url.toLocalFile();
    if (url.scheme().isEmpty())
        return url.toString();
    // Windows 盘符路径 "C:/..." 会被 QUrl 解析为 scheme="c"
    if (url.scheme().size() == 1)
        return url.scheme().toUpper() + QLatin1String(":") + url.path();
    return QString();
}

void Bridge::setConnected(bool value)
{
    if (m_connected == value)
        return;
    m_connected = value;
    emit connectedChanged();
}

void Bridge::cleanupSocket()
{
    if (!m_socket)
        return;
    m_socket->disconnect(this);
    m_socket->abort();
    m_socket->deleteLater();
    m_socket = nullptr;
}

} // namespace relay
