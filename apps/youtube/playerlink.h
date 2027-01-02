#pragma once
#include "httpserver.h"
#include "store.h"
#include <QJsonDocument>
#include <QJsonObject>
#include <QPointer>
#include <QTimer>

// The connection to the player page (player/). It serves the page to the browser on this TV, sends it commands as
// server-sent events, and receives what happens in it.
// Other web apps can reach this port too, so the Host, Origin and Sec-Fetch-Site headers must be ours: they cannot forge
// those. Without the last one, a picture with the address /commands would take the page's place.
class PlayerLink : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(bool connected READ connected NOTIFY connectedChanged)
    Q_PROPERTY(QString address READ address CONSTANT)

public:
    static constexpr int Port = 47800;       // also in apps/catalog/youtube-player and webnav/own.js

    explicit PlayerLink(QObject *parent = nullptr)
        : QObject(parent), m_server([this](const HttpServer::Request &r, QTcpSocket *s) { handle(r, s); })
    {
        if (!m_server.listen(QHostAddress::LocalHost, Port))
            qWarning("player link: %s", qPrintable(m_server.errorString()));
        m_beat.setInterval(15000);
        connect(&m_beat, &QTimer::timeout, this, [this] { if (m_page) m_page->write(": \n\n"); });
        m_beat.start();
    }
    bool connected() const { return m_page; }
    QString address() const { return QStringLiteral("http://") + QString::fromLatin1(Host) + QLatin1Char('/'); }

    // Kept until the page is there, so a command may be given before the browser has started. A video is kept until the page
    // has answered: the page that is there may belong to a browser that is just closing.
    Q_INVOKABLE void send(const QVariantMap &command)
    {
        m_last = "data: " + QJsonDocument(QJsonObject::fromVariantMap(command)).toJson(QJsonDocument::Compact) + "\n\n";
        m_unanswered = command.value(QStringLiteral("video")).toMap().value(QStringLiteral("id")).toString();
        if (m_page) { m_page->write(m_last); if (m_unanswered.isEmpty()) m_last.clear(); }
    }

signals:
    void connectedChanged();
    void received(const QVariantMap &event);

private:
    static constexpr const char *Host = "player.localhost:47800";

    void handle(const HttpServer::Request &r, QTcpSocket *s)
    {
        const QByteArray own = QByteArray("http://") + Host;
        if (r.host != Host || (!r.origin.isEmpty() && r.origin != own) || (r.method == "POST" && r.origin != own))
            return HttpServer::reply(s, 403, "text/plain", "Forbidden");
        const QString dir = QStringLiteral(":/qt/qml/TV/YouTube/player/"), fonts = QStringLiteral(":/qt/qml/TV/UI/fonts/");
        if (r.method == "POST" && r.path == "/event") {
            HttpServer::reply(s, 200, "text/plain", {});
            const QVariantMap event = QJsonDocument::fromJson(r.body).object().toVariantMap();
            if (!m_unanswered.isEmpty() && event.value(QStringLiteral("id")).toString() == m_unanswered) { m_unanswered.clear(); m_last.clear(); }
            emit received(event);
        } else if (r.method != "GET") HttpServer::reply(s, 405, "text/plain", {});
        else if (r.path == "/") {
            const QString api = Store::env(QStringLiteral("TVOS_YOUTUBE_PLAYER"), QStringLiteral("https://www.youtube.com/iframe_api"));
            HttpServer::file(s, dir + QStringLiteral("player.html"), "text/html; charset=utf-8", {{"@PLAYER_API@", api.toUtf8()}});
        } else if (r.path == "/player.js") HttpServer::file(s, dir + QStringLiteral("player.js"), "text/javascript; charset=utf-8");
        else if (r.path == "/text.ttf") HttpServer::file(s, fonts + QStringLiteral("Manrope-SemiBold.ttf"), "font/ttf");
        else if (r.path == "/bold.ttf") HttpServer::file(s, fonts + QStringLiteral("Manrope-Bold.ttf"), "font/ttf");
        else if (r.path == "/roboto.ttf") HttpServer::file(s, QStringLiteral(":/qt/qml/TV/YouTube/fonts/Roboto-Medium.ttf"), "font/ttf");
        else if (r.path == "/roboto-bold.ttf") HttpServer::file(s, QStringLiteral(":/qt/qml/TV/YouTube/fonts/Roboto-Bold.ttf"), "font/ttf");
        else if (r.path == "/icons.ttf") HttpServer::file(s, fonts + QStringLiteral("Phosphor-Fill.ttf"), "font/ttf");
        else if (r.path == "/commands" && r.site == "same-origin") attach(s);
        else HttpServer::reply(s, 404, "text/plain", "Not found");
    }
    void attach(QTcpSocket *s)
    {
        if (m_page) m_page->abort();
        m_page = s;
        connect(s, &QTcpSocket::disconnected, this, [this, s] { if (m_page == s) { m_page = nullptr; emit connectedChanged(); } });
        s->write("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\n\r\nretry: 1000\n\n" + m_last);
        if (m_unanswered.isEmpty()) m_last.clear();
        emit connectedChanged();
    }

    HttpServer m_server;
    QPointer<QTcpSocket> m_page;
    QByteArray m_last;
    QString m_unanswered;   // the video
    QTimer m_beat;
};
