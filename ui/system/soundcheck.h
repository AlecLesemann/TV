#pragma once
#include <QDataStream>
#include <QFile>
#include <QObject>
#include <QProcess>
#include <QStandardPaths>
#include <QtMath>
#include <QtQml/qqmlregistration.h>

// Plays a short chime, left then right then both, through PipeWire's pw-play.
class SoundCheck : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(bool playing READ playing NOTIFY playingChanged)
public:
    explicit SoundCheck(QObject *parent = nullptr) : QObject(parent)
    {
        connect(&m_process, &QProcess::stateChanged, this, &SoundCheck::playingChanged);
        connect(&m_process, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
            if (e == QProcess::FailedToStart) emit failed();
        });
        connect(&m_process, &QProcess::finished, this, [this](int code) { if (code != 0) emit failed(); });
    }
    bool playing() const { return m_process.state() != QProcess::NotRunning; }
    Q_INVOKABLE void play()
    {
        if (playing())
            return;
        const QString path = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation) + QStringLiteral("/tvos-chime.wav");
        if (!QFile::exists(path) && !write(path)) {
            emit failed();
            return;
        }
        m_process.start(QStringLiteral("pw-play"), {path});
    }
signals:
    void playingChanged();
    void failed();

private:
    static bool write(const QString &path)
    {
        const int rate = 48000, frames = rate * 5 / 2;
        QFile file(path);
        if (!file.open(QIODevice::WriteOnly))
            return false;
        QDataStream s(&file);
        s.setByteOrder(QDataStream::LittleEndian);
        s.writeRawData("RIFF", 4); s << quint32(36 + frames * 4); s.writeRawData("WAVEfmt ", 8);
        s << quint32(16) << quint16(1) << quint16(2) << quint32(rate) << quint32(rate * 4) << quint16(4) << quint16(16);
        s.writeRawData("data", 4); s << quint32(frames * 4);
        const auto note = [&](double t, double start, double hz) {
            const double x = t - start;
            return x < 0 ? 0.0 : qSin(2 * M_PI * hz * x) * qExp(-x * 4) * qMin(1.0, x * 200) * 0.35;
        };
        for (int i = 0; i < frames; ++i) {
            const double t = double(i) / rate, both = note(t, 1.4, 784);
            s << qint16(32000 * (note(t, 0, 523.25) + both)) << qint16(32000 * (note(t, 0.7, 659.25) + both));
        }
        return file.flush();
    }
    QProcess m_process;
};
