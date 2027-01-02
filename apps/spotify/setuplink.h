#pragma once
#include "httpserver.h"
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkInterface>
#include <QRandomGenerator>
#include <QTimer>
#include <QVariant>
#include <QtQml/qqmlregistration.h>

// While `active`, a page on the home network where the viewer pastes the keys and signs in, which nobody should have to
// do with a remote. Its address has a random part that only someone looking at the TV knows.
// The page sends an object; `received` is handled at once, and the answer is `state` as it is afterwards.
class SetupLink : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)
    Q_PROPERTY(QString address READ address NOTIFY activeChanged)
    Q_PROPERTY(QVariantMap state MEMBER m_state NOTIFY stateChanged)

public:
    explicit SetupLink(QObject *parent = nullptr)
        : QObject(parent), m_server([this](const HttpServer::Request &r, QTcpSocket *s) { handle(r, s); }) { connect(&m_look, &QTimer::timeout, this, &SetupLink::look); }
    bool active() const { return m_server.isListening(); }
    void setActive(bool on)
    {
        if (on == active()) return;
        if (on) {
            m_code.clear();
            m_wrong = 0;
            for (int i = 0; i < 5; i++) m_code += "abcdefghjkmnpqrstuvwxyz23456789"[QRandomGenerator::system()->bounded(31)];
            if (!m_server.listen(QHostAddress::AnyIPv4, Port)) qWarning("setup link: %s", qPrintable(m_server.errorString()));
            if (qEnvironmentVariableIsSet("TVOS_TRACE")) qInfo("trace setup /%s", m_code.constData()); // for the tests
            look();
            m_look.start(3000);
        } else { m_server.close(); m_look.stop(); }
        emit activeChanged();
    }
    QString address() const { return active() && !m_ip.isEmpty() ? QStringLiteral("http://%1:%2/%3").arg(m_ip).arg(Port).arg(QString::fromLatin1(m_code)) : QString(); }

signals:
    void activeChanged();
    void stateChanged();
    void received(const QVariantMap &values);

private:
    static constexpr int Port = 47802;     // also in the redirect address registered at Spotify

    // The TV's own address. It is looked up again while the page is open: the network can come up late or change.
    void look()
    {
        QString main;                      // the interface that leads to the router, when there are several
        if (QFile routes(QStringLiteral("/proc/net/route")); routes.open(QIODevice::ReadOnly))
            for (const QByteArray &line : routes.readAll().split('\n'))
                if (const QList<QByteArray> f = line.split('\t'); main.isEmpty() && f.size() > 2 && f[1] == "00000000") main = QString::fromLatin1(f[0]);
        QString found;
        for (const QNetworkInterface &i : QNetworkInterface::allInterfaces()) {
            if (!(i.flags() & QNetworkInterface::IsUp) || (i.flags() & QNetworkInterface::IsLoopBack)) continue;
            for (const QNetworkAddressEntry &a : i.addressEntries())
                if (a.ip().protocol() == QAbstractSocket::IPv4Protocol && !a.ip().isLinkLocal() && (found.isEmpty() || i.name() == main)) found = a.ip().toString();
        }
        if (found == m_ip) return;
        m_ip = found;
        emit activeChanged();
    }
    void handle(const HttpServer::Request &r, QTcpSocket *s)
    {
        // When the browser runs where 127.0.0.1 leads here, Spotify's answer arrives by itself. Its `state` is checked later.
        if (r.method == "GET" && r.path.startsWith("/callback?")) {
            emit received({{QStringLiteral("callback"), QString::fromLatin1("http://127.0.0.1" + r.path)}});
            return HttpServer::reply(s, 200, "text/plain", "Done. Look at your TV.");
        }
        if (r.path != "/" + m_code) {
            HttpServer::reply(s, 404, "text/plain", "Check the address shown on the TV.");
            if (r.path != "/favicon.ico" && ++m_wrong > 50) setActive(false); // somebody is guessing
            return;
        }
        if (r.method == "GET") return HttpServer::file(s, QStringLiteral(":/qt/qml/TV/Spotify/setup/setup.html"), "text/html; charset=utf-8");
        if (r.method != "POST") return HttpServer::reply(s, 405, "text/plain", {});
        const QVariantMap values = QJsonDocument::fromJson(r.body).object().toVariantMap();
        if (!values.isEmpty()) emit received(values);
        HttpServer::reply(s, 200, "application/json", QJsonDocument(QJsonObject::fromVariantMap(m_state)).toJson(QJsonDocument::Compact));
    }
    HttpServer m_server;
    QByteArray m_code;
    QString m_ip;
    QTimer m_look;
    QVariantMap m_state;
    int m_wrong = 0;
};
