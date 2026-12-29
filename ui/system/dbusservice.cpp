#include "dbusservice.h"

#include <QDBusArgument>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusVariant>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonArray>
#include <QJSEngine>
#include <QXmlStreamReader>
#include <QtQml>

using namespace Qt::StringLiterals;

namespace {

QVariant plain(QVariant v)
{
    if (v.metaType() == QMetaType::fromType<QJSValue>())
        v = v.value<QJSValue>().toVariant();
    if (v.metaType() == QMetaType::fromType<QDBusVariant>())
        v = v.value<QDBusVariant>().variant();
    return v;
}

// QML numbers are doubles; D-Bus is strict about types.
QVariant coerce(const QVariant &value, const QString &signature)
{
    const QVariant v = plain(value);
    if (signature == u"s") {
        if (v.metaType().id() == QMetaType::QString)
            return v;
        const QJsonValue j = QJsonValue::fromVariant(v);
        if (j.isObject())
            return QString::fromUtf8(QJsonDocument(j.toObject()).toJson(QJsonDocument::Compact));
        if (j.isArray())
            return QString::fromUtf8(QJsonDocument(j.toArray()).toJson(QJsonDocument::Compact));
        return v.toString();
    }
    if (signature == u"b")
        return v.toBool();
    if (signature == u"i")
        return QVariant::fromValue<int>(qRound(v.toDouble()));
    if (signature == u"u")
        return QVariant::fromValue<uint>(uint(qMax(0.0, v.toDouble())));
    if (signature == u"x")
        return QVariant::fromValue<qlonglong>(qlonglong(v.toDouble()));
    if (signature == u"t")
        return QVariant::fromValue<qulonglong>(qulonglong(qMax(0.0, v.toDouble())));
    if (signature == u"d")
        return v.toDouble();
    return v;
}

bool isSystemService(const QString &name)
{
    return name == u"org.tvos.Input1" || name == u"org.tvos.Update1" || name == u"org.tvos.Installer1";
}

} // namespace

DBusService::DBusService(QObject *parent)
    : QObject(parent)
    , m_bus(QDBusConnection::sessionBus())
{
}

QString DBusService::busName() const
{
    return m_service.contains(u'.') ? m_service : u"org.tvos."_s + m_service;
}

QString DBusService::path() const
{
    return u'/' + busName().replace(u'.', u'/');
}

void DBusService::setService(const QString &service)
{
    if (m_service == service)
        return;
    if (m_complete) {
        qWarning("DBusService.service cannot change after creation");
        return;
    }
    m_service = service;
    emit serviceChanged();
}

void DBusService::loadInterface()
{
    QFile file(u":/tvos/dbus/%1.xml"_s.arg(busName()));
    if (!file.open(QIODevice::ReadOnly)) {
        qWarning("No interface definition for %s", qPrintable(busName()));
        return;
    }
    QXmlStreamReader xml(&file);
    QString method;
    while (!xml.atEnd()) {
        const auto token = xml.readNext();
        if (token == QXmlStreamReader::StartElement) {
            const auto a = xml.attributes();
            if (xml.name() == u"method") {
                method = a.value(u"name").toString();
                m_inputs.insert(method, {});
            } else if (xml.name() == u"signal") {
                m_signals.append(a.value(u"name").toString());
            } else if (xml.name() == u"property") {
                m_hasProps = true;
            } else if (xml.name() == u"arg" && !method.isEmpty() && a.value(u"direction") != u"out") {
                m_inputs[method].append(a.value(u"type").toString());
            }
        } else if (token == QXmlStreamReader::EndElement && xml.name() == u"method") {
            method.clear();
        }
    }
    if (xml.hasError())
        qWarning("%s: %s", qPrintable(busName()), qPrintable(xml.errorString()));
}

void DBusService::componentComplete()
{
    m_complete = true;
    if (isSystemService(busName()) && !qEnvironmentVariableIsSet("TVOS_ALL_SESSION_BUS"))
        m_bus = QDBusConnection::systemBus();
    loadInterface();
    const QString name = busName();
    for (const QString &signal : std::as_const(m_signals))
        m_bus.connect(name, path(), name, signal, this, SLOT(onSignal(QDBusMessage)));
    if (m_hasProps)
        m_bus.connect(name, path(), u"org.freedesktop.DBus.Properties"_s, u"PropertiesChanged"_s, this,
                      SLOT(onPropertiesChanged(QDBusMessage)));

    m_watcher = new QDBusServiceWatcher(name, m_bus, QDBusServiceWatcher::WatchForOwnerChange, this);
    connect(m_watcher, &QDBusServiceWatcher::serviceOwnerChanged, this,
            [this](const QString &, const QString &, const QString &owner) {
                setAvailable(false);
                if (!owner.isEmpty())
                    setAvailable(true);
            });
    QDBusMessage ask = QDBusMessage::createMethodCall(u"org.freedesktop.DBus"_s, u"/org/freedesktop/DBus"_s,
                                                      u"org.freedesktop.DBus"_s, u"NameHasOwner"_s);
    ask << name;
    auto *watcher = new QDBusPendingCallWatcher(m_bus.asyncCall(ask), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this](QDBusPendingCallWatcher *w) {
        w->deleteLater();
        const QDBusPendingReply<bool> reply = *w;
        if (reply.isValid() && reply.value())
            setAvailable(true);
    });
}

void DBusService::setAvailable(bool available)
{
    if (m_available == available)
        return;
    m_available = available;
    if (available)
        refresh();
    emit availableChanged();
}

void DBusService::refresh()
{
    if (!m_hasProps)
        return;
    QDBusMessage ask =
        QDBusMessage::createMethodCall(busName(), path(), u"org.freedesktop.DBus.Properties"_s, u"GetAll"_s);
    ask << busName();
    auto *watcher = new QDBusPendingCallWatcher(m_bus.asyncCall(ask), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this](QDBusPendingCallWatcher *w) {
        w->deleteLater();
        const QDBusPendingReply<QVariantMap> reply = *w;
        if (!reply.isValid())
            return;
        m_props = reply.value();
        emit propsChanged();
    });
}

void DBusService::onSignal(const QDBusMessage &message)
{
    QVariantList args;
    for (const QVariant &v : message.arguments())
        args.append(plain(v));
    emit signalReceived(message.member(), args);
}

void DBusService::onPropertiesChanged(const QDBusMessage &message)
{
    const QVariantList args = message.arguments();
    if (args.size() < 2 || args.at(0).toString() != busName())
        return;
    const QVariantMap changed = qdbus_cast<QVariantMap>(args.at(1));
    for (auto it = changed.cbegin(); it != changed.cend(); ++it)
        m_props.insert(it.key(), plain(it.value()));
    if (args.size() > 2 && !args.at(2).toStringList().isEmpty())
        refresh();
    emit propsChanged();
}

void DBusService::call(const QString &method, const QVariantList &args, const QJSValue &callback)
{
    invoke(method, args, callback, false);
}

void DBusService::json(const QString &method, const QVariantList &args, const QJSValue &callback)
{
    invoke(method, args, callback, true);
}

void DBusService::invoke(const QString &method, const QVariantList &args, const QJSValue &callback, bool parse)
{
    QDBusMessage message = QDBusMessage::createMethodCall(busName(), path(), busName(), method);
    const auto inputs = m_inputs.constFind(method);
    if (inputs == m_inputs.constEnd())
        qWarning("%s has no method %s", qPrintable(busName()), qPrintable(method));
    else if (inputs->size() != args.size())
        qWarning("%s.%s takes %lld arguments, got %lld", qPrintable(busName()), qPrintable(method),
                 qlonglong(inputs->size()), qlonglong(args.size()));
    QVariantList typed;
    for (qsizetype i = 0; i < args.size(); ++i)
        typed.append(inputs != m_inputs.constEnd() && i < inputs->size() ? coerce(args.at(i), inputs->at(i))
                                                                       : plain(args.at(i)));
    message.setArguments(typed);
    message.setAutoStartService(false);

    auto *watcher = new QDBusPendingCallWatcher(m_bus.asyncCall(message, 30000), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this,
            [this, callback, parse, method](QDBusPendingCallWatcher *w) {
                w->deleteLater();
                QJSEngine *engine = qjsEngine(this);
                const QDBusMessage reply = w->reply();
                QJSValue error(QJSValue::NullValue);
                QJSValue result(QJSValue::NullValue);
                if (reply.type() == QDBusMessage::ErrorMessage) {
                    QString name = reply.errorName();
                    if (name.startsWith(u"org.tvos.Error."))
                        name = name.mid(15);
                    else if (name == u"org.freedesktop.DBus.Error.ServiceUnknown"
                             || name == u"org.freedesktop.DBus.Error.NameHasNoOwner")
                        name = u"Unavailable"_s;
                    if (!callback.isCallable()) {
                        qWarning("%s.%s: %s: %s", qPrintable(busName()), qPrintable(method), qPrintable(name),
                                 qPrintable(reply.errorMessage()));
                        return;
                    }
                    error = engine->newObject();
                    error.setProperty(u"name"_s, name);
                    error.setProperty(u"message"_s, reply.errorMessage());
                } else if (!callback.isCallable() || !engine) {
                    return;
                } else if (!reply.arguments().isEmpty()) {
                    const QVariant value = plain(reply.arguments().constFirst());
                    if (parse) {
                        QJsonParseError parseError;
                        // Wrapped because a bare value such as 5 or "text" is valid here.
                        const auto doc =
                            QJsonDocument::fromJson("[" + value.toString().toUtf8() + "]", &parseError);
                        if (parseError.error != QJsonParseError::NoError) {
                            error = engine->newObject();
                            error.setProperty(u"name"_s, u"Failed"_s);
                            error.setProperty(u"message"_s, parseError.errorString());
                        } else {
                            result = engine->toScriptValue(doc.array().at(0));
                        }
                    } else {
                        result = engine->toScriptValue(value);
                    }
                }
                QJSValue fn = callback;
                const QJSValue outcome = fn.call({result, error});
                if (outcome.isError())
                    qWarning("%s:%d: %s", qPrintable(outcome.property(u"fileName"_s).toString()),
                             outcome.property(u"lineNumber"_s).toInt(), qPrintable(outcome.toString()));
            });
}
