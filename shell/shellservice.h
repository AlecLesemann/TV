#pragma once
#include <QDBusContext>
#include <QObject>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

// org.tvos.Shell1 on the session bus. QML implements the behaviour.
class ShellService : public QObject, protected QDBusContext
{
    Q_OBJECT
    QML_ELEMENT
    Q_CLASSINFO("D-Bus Interface", "org.tvos.Shell1")
    Q_PROPERTY(QString Overlay READ overlay NOTIFY overlayChanged SCRIPTABLE true)

public:
    explicit ShellService(QObject *parent = nullptr);
    QString overlay() const { return m_overlay; }
    Q_INVOKABLE void setOverlay(const QString &overlay);
    // True once per login session, so that a restarted shell does not ask who is watching again.
    Q_INVOKABLE bool firstStart() const;
    // Saves what is on the screen with the TV's photos; screenshotTaken says how that went.
    Q_INVOKABLE void screenshot();

public slots:
    Q_SCRIPTABLE void ShowOverlay(const QString &name);
    Q_SCRIPTABLE void HideOverlay();
    Q_SCRIPTABLE void Toast(const QString &message, const QString &options);

signals:
    void overlayChanged();
    void screenshotTaken(bool ok);
    void showRequested(const QString &name);
    void hideRequested();
    void toastRequested(const QString &message, const QVariantMap &options);

private:
    QString m_overlay;
};
