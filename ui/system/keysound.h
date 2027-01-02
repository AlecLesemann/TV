#pragma once
#include <QCoreApplication>
#include <QDataStream>
#include <QElapsedTimer>
#include <QFile>
#include <QKeyEvent>
#include <QObject>
#include <QProcess>
#include <QStandardPaths>
#include <QtMath>
#include <QtQml/qqmlregistration.h>

// A soft tick for every button, when `enabled`. The sound server keeps the sample, so a press only asks for it.
class KeySound : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)
public:
    explicit KeySound(QObject *parent = nullptr) : QObject(parent) {}
    bool enabled() const { return m_enabled; }
    void setEnabled(bool on)
    {
        if (on == m_enabled)
            return;
        m_enabled = on;
        if (on) {
            const QString path = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation) + QStringLiteral("/tvos-tick.wav");
            if (write(path))
                QProcess::startDetached(QStringLiteral("pactl"), {QStringLiteral("upload-sample"), path, QStringLiteral("tvos-tick")});
            qApp->installEventFilter(this);
        } else {
            qApp->removeEventFilter(this);
        }
        emit enabledChanged();
    }
    bool eventFilter(QObject *target, QEvent *event) override
    {
        if (event->type() == QEvent::KeyPress && target->isWindowType() && (!m_last.isValid() || m_last.elapsed() > 90)) {
            m_last.start();
            QProcess::startDetached(QStringLiteral("pactl"), {QStringLiteral("play-sample"), QStringLiteral("tvos-tick")});
        }
        return false;
    }
signals:
    void enabledChanged();

private:
    static bool write(const QString &path)
    {
        const int rate = 48000, frames = rate / 25;
        QFile file(path);
        if (!file.open(QIODevice::WriteOnly))
            return false;
        QDataStream s(&file);
        s.setByteOrder(QDataStream::LittleEndian);
        s.writeRawData("RIFF", 4); s << quint32(36 + frames * 2); s.writeRawData("WAVEfmt ", 8);
        s << quint32(16) << quint16(1) << quint16(1) << quint32(rate) << quint32(rate * 2) << quint16(2) << quint16(16);
        s.writeRawData("data", 4); s << quint32(frames * 2);
        for (int i = 0; i < frames; ++i) {
            const double t = double(i) / rate;
            s << qint16(32000 * 0.16 * qSin(2 * M_PI * 1250 * t) * qExp(-t * 190) * qMin(1.0, t * 3000));
        }
        return file.flush();
    }
    bool m_enabled = false;
    QElapsedTimer m_last;
};
