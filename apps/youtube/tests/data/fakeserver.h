#pragma once
#include "httpserver.h"
#include <QFile>
#include <QFileInfo>
#include <QJSEngine>
#include <QPointer>
#include <QQmlEngine>
#include <QTimer>
#include <QUrlQuery>

// A web server whose answers the test writes in JavaScript:
//   answer: (method, path, query, body) => ({status, body, delay})     null: never answer
class FakeServer : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QJSValue answer READ answer WRITE setAnswer NOTIFY answerChanged)

public:
    explicit FakeServer(QObject *parent = nullptr)
        : QObject(parent), m_server([this](const HttpServer::Request &r, QTcpSocket *s) { handle(r, s); }) { setOnline(true); }
    QJSValue answer() const { return m_answer; }
    void setAnswer(const QJSValue &a) { m_answer = a; emit answerChanged(); }
    Q_INVOKABLE bool setOnline(bool on)
    {
        if (!on) { m_server.close(); return true; }
        return m_server.isListening() || m_server.listen(QHostAddress::LocalHost, 47899);
    }
    Q_INVOKABLE static void put(const QString &file, const QString &text)
    {
        QFile f(qEnvironmentVariable("TVOS_STATE_DIR") + "/" + file);
        if (text.isEmpty()) f.remove();
        else if (f.open(QIODevice::WriteOnly)) f.write(text.toUtf8());
    }
    Q_INVOKABLE static QString text(const QString &file)
    {
        QFile f(qEnvironmentVariable("TVOS_STATE_DIR") + "/" + file);
        return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.readAll()) : QString();
    }
    Q_INVOKABLE static bool isPrivate(const QString &file)
    {
        const auto others = QFile::ReadGroup | QFile::WriteGroup | QFile::ReadOther | QFile::WriteOther;
        const QFileInfo f(qEnvironmentVariable("TVOS_STATE_DIR") + "/" + file);
        return f.exists() && !(f.permissions() & others);
    }

signals:
    void answerChanged();

private:
    static QJSValue map(QJSEngine *e, const QByteArray &encoded)
    {
        QJSValue o = e->newObject();
        for (const auto &[k, v] : QUrlQuery(QString::fromUtf8(encoded)).queryItems(QUrl::FullyDecoded)) o.setProperty(k, v);
        return o;
    }
    void handle(const HttpServer::Request &r, QTcpSocket *s)
    {
        QJSEngine *e = qmlEngine(this);
        const qsizetype q = r.path.indexOf('?');
        const QJSValue a = m_answer.call({QString::fromUtf8(r.method), QString::fromUtf8(q < 0 ? r.path : r.path.first(q)), map(e, q < 0 ? QByteArray() : r.path.mid(q + 1)), map(e, r.body)});
        if (a.isError()) qWarning("stand-in: %s", qPrintable(a.toString()));
        if (!a.isObject()) return;
        const int status = a.property("status").toInt();
        const QByteArray body = a.property("body").toString().toUtf8();
        QTimer::singleShot(a.property("delay").toInt(), s, [=] { HttpServer::reply(s, status, "application/json", body); });
    }
    HttpServer m_server;
    QJSValue m_answer;
};
