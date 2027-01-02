#pragma once
#include <QHash>
#include <QHostAddress>
#include <QTcpServer>
#include <QTcpSocket>
#include <functional>

// Just enough HTTP for one page on this TV and one form on the home network.
class HttpServer : public QTcpServer
{
    Q_OBJECT
public:
    struct Request { QByteArray method, path, host, origin, site, body; };
    using Handler = std::function<void(const Request &, QTcpSocket *)>;

    explicit HttpServer(Handler handler, QObject *parent = nullptr);
    static void reply(QTcpSocket *to, int status, const QByteArray &type, const QByteArray &body);
    static void file(QTcpSocket *to, const QString &path, const QByteArray &type, const QHash<QByteArray, QByteArray> &values = {});

private:
    void read(QTcpSocket *socket);
    Handler m_handler;
};
