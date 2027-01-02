#pragma once
#include "httpserver.h"
#include "store.h"
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkInterface>
#include <QRandomGenerator>
#include <QTimer>
#include <QtQml/qqmlregistration.h>
#include <memory>
#include <utility>

// While `active`, a form on the home network for giving the TV its Google API client, which nobody should have to type
// with a remote. The address has a random part that only someone looking at the TV knows.
class SetupLink : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)
    Q_PROPERTY(bool keyOnly MEMBER m_keyOnly) // ask for the API key and nothing else
    Q_PROPERTY(QString address READ address NOTIFY activeChanged)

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
    // The TV's own address on the home network. It is looked up again while the form is open: the network can come up
    // late or change.
    QString address() const { return active() && !m_ip.isEmpty() ? QStringLiteral("http://%1:%2/%3").arg(m_ip).arg(Port).arg(QString::fromLatin1(m_code)) : QString(); }

signals:
    void activeChanged();
    void received(const QString &id, const QString &secret, const QString &key);

private:
    static constexpr int Port = 47801;

    void look()
    {
        // The interface that leads to the router, when there are several.
        QString main;
        if (QFile routes(QStringLiteral("/proc/net/route")); routes.open(QIODevice::ReadOnly))
            for (const QByteArray &line : routes.readAll().split('\n'))
                if (const QList<QByteArray> f = line.split('\t'); main.isEmpty() && f.size() > 2 && f[1] == "00000000") main = QString::fromLatin1(f[0]);
        // VirtualBox's NAT address cannot be reached from outside, so it comes last even when it leads to the internet.
        const auto rank = [](const QHostAddress &ip, bool leads) { return ip == QHostAddress(QStringLiteral("10.0.2.15")) ? 1 : leads ? 3 : 2; };
        int best = 0;
        QString found;
        for (const QNetworkInterface &i : QNetworkInterface::allInterfaces()) {
            if (!(i.flags() & QNetworkInterface::IsUp) || (i.flags() & QNetworkInterface::IsLoopBack)) continue;
            for (const QNetworkAddressEntry &a : i.addressEntries())
                if (a.ip().protocol() == QAbstractSocket::IPv4Protocol && !a.ip().isLinkLocal() && rank(a.ip(), i.name() == main) > best) { best = rank(a.ip(), i.name() == main); found = a.ip().toString(); }
        }
        if (found == m_ip) return;
        m_ip = found;
        emit activeChanged();
    }
    void handle(const HttpServer::Request &r, QTcpSocket *s)
    {
        if (r.path != "/" + m_code) {
            HttpServer::reply(s, 404, "text/plain", "Check the address shown on the TV.");
            if (r.path != "/favicon.ico" && ++m_wrong > 50) setActive(false); // somebody is guessing
            return;
        }
        if (r.method == "GET") return HttpServer::file(s, QStringLiteral(":/qt/qml/TV/YouTube/player/setup.html"), "text/html; charset=utf-8", {{"@MODE@", m_keyOnly ? "key" : "all"}});
        const QJsonObject o = QJsonDocument::fromJson(r.body).object();
        const QString id = o.value(QLatin1String("id")).toString().trimmed(), secret = o.value(QLatin1String("secret")).toString().trimmed(), key = o.value(QLatin1String("key")).toString().trimmed();
        const bool good = r.method == "POST" && (m_keyOnly ? Store::goodKey(key) : Store::goodClient(id, secret) && (key.isEmpty() || Store::goodKey(key)));
        HttpServer::reply(s, good ? 200 : 400, "text/plain", {});
        if (!good) return;
        // Taking the values closes this page of the app and the server with it, so let the answer leave first.
        const auto tell = [this, told = std::make_shared<bool>(false), id, secret, key] { if (!std::exchange(*told, true)) emit received(id, secret, key); };
        connect(s, &QTcpSocket::disconnected, this, tell, Qt::QueuedConnection);
        QTimer::singleShot(2000, this, tell);
    }
    HttpServer m_server;
    bool m_keyOnly = false;
    QByteArray m_code;
    QString m_ip;
    QTimer m_look;
    int m_wrong = 0;
};
