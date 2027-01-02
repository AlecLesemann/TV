#pragma once
#include <QElapsedTimer>
#include <QNetworkAccessManager>
#include <QFile>
#include <QNetworkReply>
#include <QRegularExpression>
#include <QTimer>
#include <QtQml/qqmlregistration.h>

// Measures the download speed for a few seconds with a file the TV gets its updates from, so no other service learns
// anything. Several connections at once, and the slow first second doesn't count.
class SpeedTest : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QString address MEMBER m_address)
    Q_PROPERTY(bool running READ running NOTIFY changed)
    Q_PROPERTY(double megabits READ megabits NOTIFY changed)   // a second
    Q_PROPERTY(double progress READ progress NOTIFY changed)
    Q_PROPERTY(bool failed READ failed NOTIFY changed)
public:
    explicit SpeedTest(QObject *parent = nullptr) : QObject(parent)
    {
        m_tick.setInterval(250);
        connect(&m_tick, &QTimer::timeout, this, &SpeedTest::tick);
    }
    ~SpeedTest() override { stop(); }
    bool running() const { return m_tick.isActive(); }
    double megabits() const { return m_megabits; }
    double progress() const { return m_progress; }
    bool failed() const { return m_failed; }

    // `version` is the one that is installed: its files are where the TV's updates come from.
    Q_INVOKABLE void start(const QString &version)
    {
        stop();
        if (m_address.isEmpty()) {
            QFile file(QStringLiteral("/usr/lib/sysupdate.d/10-root.transfer"));
            static const QRegularExpression path(QStringLiteral("Path=(https://\\S+/)latest/download/"));
            const auto found = path.match(file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readAll()) : QString());
            if (found.hasMatch()) m_address = found.captured(1) + QStringLiteral("download/v%1/tvos_%1.root.erofs").arg(version);
        }
        m_bytes = m_counted = 0; m_megabits = m_progress = 0; m_failed = false;
        m_from.invalidate();
        m_clock.start();
        m_tick.start();
        for (int i = 0; i < 4; ++i) open();
        emit changed();
    }
    Q_INVOKABLE void stop()
    {
        m_tick.stop();
        const auto all = std::exchange(m_replies, {});
        for (auto *r : all) { r->disconnect(this); r->abort(); r->deleteLater(); }
        emit changed();
    }
signals:
    void changed();

private:
    static constexpr int kTime = 8000;
    void open()
    {
        QNetworkRequest request{QUrl(m_address)};
        request.setRawHeader("Cache-Control", "no-cache");
        auto *r = m_net.get(request);
        r->setReadBufferSize(1 << 20);
        m_replies << r;
        connect(r, &QNetworkReply::readyRead, this, [this, r] {
            if (!m_from.isValid()) m_from.start();
            m_bytes += r->readAll().size();
        });
        connect(r, &QNetworkReply::finished, this, [this, r] {
            m_replies.removeOne(r);
            r->deleteLater();
            if (!running()) return;
            if (r->error() != QNetworkReply::NoError) {
                if (m_replies.isEmpty()) { m_failed = true; stop(); }
            } else open();
        });
    }
    void tick()
    {
        if (!m_from.isValid()) {
            if (m_clock.elapsed() > 10000) { m_failed = true; stop(); }
            return;
        }
        const qint64 t = m_from.elapsed();
        if (!m_counted && t >= 1000) { m_counted = m_bytes; m_start = t; }
        else if (m_counted && t > m_start) m_megabits = (m_bytes - m_counted) * 8.0 / 1000 / (t - m_start);
        m_progress = qMin(1.0, double(t) / kTime);
        if (t >= kTime) stop(); else emit changed();
    }
    QNetworkAccessManager m_net;
    QList<QNetworkReply *> m_replies;
    QString m_address;
    QTimer m_tick;
    QElapsedTimer m_clock, m_from;
    qint64 m_bytes = 0, m_counted = 0, m_start = 0;
    double m_megabits = 0, m_progress = 0;
    bool m_failed = false;
};
