#pragma once
#include "httpserver.h"
#include "store.h"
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
    Q_PROPERTY(QString address READ address NOTIFY activeChanged)

public:
    explicit SetupLink(QObject *parent = nullptr)
        : QObject(parent), m_server([this](const HttpServer::Request &r, QTcpSocket *s) { handle(r, s); }) {}
    bool active() const { return m_server.isListening(); }
    void setActive(bool on)
    {
        if (on == active()) return;
        if (on) {
            m_code.clear();
            m_wrong = 0;
            for (int i = 0; i < 5; i++) m_code += "abcdefghjkmnpqrstuvwxyz23456789"[QRandomGenerator::system()->bounded(31)];
            if (!m_server.listen(QHostAddress::AnyIPv4, 47801)) qWarning("setup link: %s", qPrintable(m_server.errorString()));
            if (qEnvironmentVariableIsSet("TVOS_TRACE")) qInfo("trace setup /%s", m_code.constData()); // for the tests
        } else m_server.close();
        emit activeChanged();
    }
    QString address() const
    {
        if (!active()) return {};
        for (const QNetworkInterface &i : QNetworkInterface::allInterfaces()) {
            if (!(i.flags() & QNetworkInterface::IsUp) || (i.flags() & QNetworkInterface::IsLoopBack)) continue;
            for (const QNetworkAddressEntry &a : i.addressEntries())
                if (a.ip().protocol() == QAbstractSocket::IPv4Protocol && !a.ip().isLinkLocal())
                    return QStringLiteral("http://%1:47801/%2").arg(a.ip().toString(), QString::fromLatin1(m_code));
        }
        return {};
    }

signals:
    void activeChanged();
    void received(const QString &id, const QString &secret);

private:
    void handle(const HttpServer::Request &r, QTcpSocket *s)
    {
        if (r.path != "/" + m_code) {
            HttpServer::reply(s, 404, "text/plain", "Check the address shown on the TV.");
            if (r.path != "/favicon.ico" && ++m_wrong > 50) setActive(false); // somebody is guessing
            return;
        }
        if (r.method == "GET") return HttpServer::file(s, QStringLiteral(":/qt/qml/TV/YouTube/player/setup.html"), "text/html; charset=utf-8");
        const QJsonObject o = QJsonDocument::fromJson(r.body).object();
        const QString id = o.value(QLatin1String("id")).toString().trimmed(), secret = o.value(QLatin1String("secret")).toString().trimmed();
        const bool good = r.method == "POST" && Store::goodClient(id, secret);
        HttpServer::reply(s, good ? 200 : 400, "text/plain", {});
        if (!good) return;
        // Taking the values closes this page of the app and the server with it, so let the answer leave first.
        const auto tell = [this, told = std::make_shared<bool>(false), id, secret] { if (!std::exchange(*told, true)) emit received(id, secret); };
        connect(s, &QTcpSocket::disconnected, this, tell, Qt::QueuedConnection);
        QTimer::singleShot(2000, this, tell);
    }
    HttpServer m_server;
    QByteArray m_code;
    int m_wrong = 0;
};
