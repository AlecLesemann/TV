#include "shellservice.h"

#include <QDBusConnection>
#include <QDBusError>
#include <QDBusMessage>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QProcess>
#include <QStandardPaths>
#include <QJsonDocument>
#include <QJsonObject>

using namespace Qt::StringLiterals;

ShellService::ShellService(QObject *parent)
    : QObject(parent)
{
    auto bus = QDBusConnection::sessionBus();
    bus.registerObject(u"/org/tvos/Shell1"_s, this,
                       QDBusConnection::ExportScriptableSlots | QDBusConnection::ExportScriptableProperties);
    if (!bus.registerService(u"org.tvos.Shell1"_s))
        qWarning("Could not own org.tvos.Shell1: %s", qPrintable(bus.lastError().message()));
}

void ShellService::setOverlay(const QString &overlay)
{
    if (m_overlay == overlay)
        return;
    m_overlay = overlay;
    emit overlayChanged();
    auto signal = QDBusMessage::createSignal(u"/org/tvos/Shell1"_s, u"org.freedesktop.DBus.Properties"_s,
                                             u"PropertiesChanged"_s);
    signal << u"org.tvos.Shell1"_s << QVariantMap{{u"Overlay"_s, overlay}} << QStringList{};
    QDBusConnection::sessionBus().send(signal);
}

bool ShellService::firstStart() const
{
    QFile marker(QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation) + u"/tvos-shell-started"_s);
    if (marker.exists())
        return false;
    if (!marker.open(QIODevice::WriteOnly))
        qWarning("Could not write %s", qPrintable(marker.fileName()));
    return true;
}

void ShellService::ShowOverlay(const QString &name)
{
    static const QStringList known{u"quick-settings"_s, u"search"_s, u"power"_s, u"profiles"_s, u"screensaver"_s, u"picture-off"_s, u"forecast"_s, u"whats-new"_s};
    if (!known.contains(name)) {
        sendErrorReply(u"org.tvos.Error.InvalidArgument"_s, u"Unknown overlay: "_s + name);
        return;
    }
    emit showRequested(name);
}

void ShellService::screenshot()
{
    const QString state = qEnvironmentVariable("TVOS_STATE_DIR", u"/var/lib/tvos"_s);
    const QString dir = qEnvironmentVariable("TVOS_MEDIA_DIR", state + u"/media"_s) + u"/Photos"_s;
    QDir().mkpath(dir);
    auto *grim = new QProcess(this);
    connect(grim, &QProcess::finished, this, [=, this](int code) { emit screenshotTaken(code == 0); grim->deleteLater(); });
    connect(grim, &QProcess::errorOccurred, this, [=, this](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) { emit screenshotTaken(false); grim->deleteLater(); }
    });
    grim->start(u"grim"_s, {dir + u"/Screenshot "_s + QDateTime::currentDateTime().toString(u"yyyy-MM-dd HH.mm.ss"_s) + u".png"_s});
}

void ShellService::HideOverlay()
{
    emit hideRequested();
}

void ShellService::Toast(const QString &message, const QString &options)
{
    emit toastRequested(message, QJsonDocument::fromJson(options.toUtf8()).object().toVariantMap());
}
