#pragma once
#include <QDBusMessage>
#include <QDBusConnection>
#include <QDBusServiceWatcher>
#include <QHash>
#include <QJSValue>
#include <QObject>
#include <QVariant>
#include <QtQml/qqmlregistration.h>
#include <QQmlParserStatus>

// Client for one org.tvos interface. Argument types come from interfaces/dbus/*.xml, which are built in.
//
//   DBusService {
//       id: apps
//       service: "Apps1"
//       onAvailableChanged: if (available) reload()          // also fires when the service restarts
//       onSignalReceived: (name, args) => { ... }
//   }
//   apps.call("Launch", ["youtube", {}], (result, error) => { ... })   // result is the raw value
//   apps.json("List", [], (result, error) => { ... })                  // result is the parsed JSON
//
// error is null, or {name: "Denied", message: "..."} with the org.tvos.Error. prefix removed.
// Objects and arrays given for a string argument are sent as JSON.
class DBusService : public QObject, public QQmlParserStatus
{
    Q_OBJECT
    QML_ELEMENT
    Q_INTERFACES(QQmlParserStatus)
    Q_PROPERTY(QString service READ service WRITE setService NOTIFY serviceChanged)
    Q_PROPERTY(bool available READ available NOTIFY availableChanged)
    // D-Bus properties of the interface, kept up to date by PropertiesChanged.
    Q_PROPERTY(QVariantMap props READ props NOTIFY propsChanged)

public:
    explicit DBusService(QObject *parent = nullptr);

    QString service() const { return m_service; }
    void setService(const QString &service);
    bool available() const { return m_available; }
    QVariantMap props() const { return m_props; }

    Q_INVOKABLE void call(const QString &method, const QVariantList &args = {}, const QJSValue &callback = {});
    Q_INVOKABLE void json(const QString &method, const QVariantList &args = {}, const QJSValue &callback = {});
    Q_INVOKABLE void refresh();

    void classBegin() override {}
    void componentComplete() override;

signals:
    void serviceChanged();
    void availableChanged();
    void propsChanged();
    void signalReceived(const QString &name, const QVariantList &args);

private slots:
    void onSignal(const QDBusMessage &message);
    void onPropertiesChanged(const QDBusMessage &message);

private:
    void invoke(const QString &method, const QVariantList &args, const QJSValue &callback, bool parse);
    void loadInterface();
    void setAvailable(bool available);
    QString busName() const;
    QString path() const;

    QString m_service;
    QDBusConnection m_bus;
    QDBusServiceWatcher *m_watcher = nullptr;
    QHash<QString, QStringList> m_inputs; // method to argument signatures
    QStringList m_signals;
    QVariantMap m_props;
    bool m_hasProps = false;
    bool m_available = false;
    bool m_complete = false;
};
