#include "httpserver.h"

#include <QFile>
#include <QTimer>

HttpServer::HttpServer(Handler handler, QObject *parent) : QTcpServer(parent), m_handler(std::move(handler))
{
    setMaxPendingConnections(16);
    connect(this, &QTcpServer::newConnection, this, [this] {
        while (QTcpSocket *s = nextPendingConnection()) {
            connect(s, &QTcpSocket::disconnected, s, &QObject::deleteLater);
            connect(s, &QTcpSocket::readyRead, this, [this, s] { read(s); });
            QTimer::singleShot(10000, s, [s] { if (!s->property("done").toBool()) s->abort(); });
        }
    });
}

void HttpServer::read(QTcpSocket *s)
{
    if (s->property("done").toBool()) { s->readAll(); return; }
    if (s->bytesAvailable() > 64 * 1024) { s->abort(); return; }
    const QByteArray data = s->peek(64 * 1024);
    const qsizetype end = data.indexOf("\r\n\r\n");
    if (end < 0)
        return;
    const QList<QByteArray> lines = data.first(end).split('\n');
    const QList<QByteArray> first = lines[0].trimmed().split(' ');
    if (first.size() != 3) { s->abort(); return; }
    Request r{first[0], first[1], {}, {}, {}, {}};
    qsizetype length = 0;
    for (const QByteArray &line : lines.mid(1)) {
        const qsizetype colon = line.indexOf(':');
        const QByteArray name = line.first(qMax<qsizetype>(0, colon)).trimmed().toLower(), value = line.mid(colon + 1).trimmed();
        if (name == "host") r.host = value.toLower();
        else if (name == "origin") r.origin = value.toLower();
        else if (name == "sec-fetch-site") r.site = value.toLower();
        else if (name == "content-length") length = value.toLongLong();
    }
    if (length < 0 || length > 32 * 1024) { s->abort(); return; }
    if (data.size() < end + 4 + length)
        return;
    r.body = data.mid(end + 4, length);
    s->readAll();
    s->setProperty("done", true);
    m_handler(r, s);
}

void HttpServer::reply(QTcpSocket *to, int status, const QByteArray &type, const QByteArray &body)
{
    to->write("HTTP/1.1 " + QByteArray::number(status) + (status < 300 ? " OK" : " Error") + "\r\nContent-Type: " + type
              + "\r\nContent-Length: " + QByteArray::number(body.size())
              + "\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY"
                "\r\nReferrer-Policy: strict-origin-when-cross-origin\r\nConnection: close\r\n\r\n" + body);
    to->disconnectFromHost();
}

void HttpServer::file(QTcpSocket *to, const QString &path, const QByteArray &type, const QHash<QByteArray, QByteArray> &values)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return reply(to, 404, "text/plain", "Not found");
    QByteArray body = f.readAll();
    for (auto i = values.begin(); i != values.end(); ++i)
        body.replace(i.key(), i.value());
    reply(to, 200, type, body);
}
