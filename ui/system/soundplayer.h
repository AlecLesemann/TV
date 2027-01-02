#pragma once
#include <QDataStream>
#include <QFile>
#include <QObject>
#include <QProcess>
#include <QStandardPaths>
#include <QtMath>
#include <QtQml/qqmlregistration.h>

// Plays one thing at a time in a process of its own: a radio station, a made-up noise, or the sound of an alarm.
class SoundPlayer : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(bool playing READ playing NOTIFY playingChanged)
public:
    explicit SoundPlayer(QObject *parent = nullptr) : QObject(parent)
    {
        connect(&m_process, &QProcess::stateChanged, this, &SoundPlayer::playingChanged);
        connect(&m_process, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
            if (e == QProcess::FailedToStart) { m_rings = 0; emit failed(); }
        });
        connect(&m_process, &QProcess::finished, this, [this] {
            if (m_stopping) return;
            if (m_rings > 1) { --m_rings; startRing(); }
            else if (m_rings == 0) emit failed(); // a station or a noise never ends by itself
            else m_rings = 0;
        });
    }
    ~SoundPlayer() override { stop(); }
    bool playing() const { return m_process.state() != QProcess::NotRunning; }

    Q_INVOKABLE void station(const QString &url)
    {
        if (!url.startsWith(QLatin1String("http://")) && !url.startsWith(QLatin1String("https://"))) { emit failed(); return; }
        ffplay({QStringLiteral("-protocol_whitelist"), QStringLiteral("http,https,tcp,tls,crypto,httpproxy"), QStringLiteral("-vn"), QStringLiteral("-i"), url});
    }
    // `filter` is a source for ffmpeg, such as "anoisesrc=c=pink".
    Q_INVOKABLE void noise(const QString &filter) { ffplay({QStringLiteral("-f"), QStringLiteral("lavfi"), QStringLiteral("-i"), filter}); }
    // Two soft notes, `times` over.
    Q_INVOKABLE void ring(int times)
    {
        stop();
        m_rings = times;
        startRing();
    }
    Q_INVOKABLE void stop()
    {
        m_rings = 0;
        if (!playing()) return;
        m_stopping = true;
        m_process.terminate();
        if (!m_process.waitForFinished(300)) { m_process.kill(); m_process.waitForFinished(300); }
        m_stopping = false;
    }
signals:
    void playingChanged();
    void failed();

private:
    void ffplay(const QStringList &what)
    {
        stop();
        m_process.start(QStringLiteral("ffplay"), QStringList{QStringLiteral("-nodisp"), QStringLiteral("-nostats"), QStringLiteral("-loglevel"), QStringLiteral("error")} + what);
    }
    void startRing()
    {
        const QString path = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation) + QStringLiteral("/tvos-ring.wav");
        if (!QFile::exists(path) && !write(path)) { m_rings = 0; emit failed(); return; }
        m_process.start(QStringLiteral("pw-play"), {path});
    }
    static bool write(const QString &path)
    {
        const int rate = 48000, frames = rate * 3 / 2;
        QFile file(path);
        if (!file.open(QIODevice::WriteOnly))
            return false;
        QDataStream s(&file);
        s.setByteOrder(QDataStream::LittleEndian);
        s.writeRawData("RIFF", 4); s << quint32(36 + frames * 2); s.writeRawData("WAVEfmt ", 8);
        s << quint32(16) << quint16(1) << quint16(1) << quint32(rate) << quint32(rate * 2) << quint16(2) << quint16(16);
        s.writeRawData("data", 4); s << quint32(frames * 2);
        const auto note = [](double x, double hz) { return x < 0 ? 0.0 : (qSin(2 * M_PI * hz * x) + 0.3 * qSin(4 * M_PI * hz * x)) * qExp(-x * 5) * qMin(1.0, x * 300) * 0.4; };
        for (int i = 0; i < frames; ++i) {
            const double t = double(i) / rate;
            s << qint16(32000 * qBound(-1.0, note(t, 880) + note(t - 0.18, 1174.66) + note(t - 0.36, 1318.5), 1.0));
        }
        return file.flush();
    }
    QProcess m_process;
    int m_rings = 0;
    bool m_stopping = false;
};
