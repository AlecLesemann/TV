#pragma once
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QSaveFile>
#include <QVariant>
#include <QtQml/qqmlregistration.h>

// Small JSON files, readable by this user only. `profile` is the active TV profile, so sign-ins stay apart.
//   Store.read("account") -> object        Store.write("account", object)        an empty object deletes the file
// "client" is the Google API client and is shared by all profiles. An image may bring one in /usr/share/tvos.
class Store : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QString profile MEMBER m_profile NOTIFY profileChanged)

public:
    using QObject::QObject;

    Q_INVOKABLE QVariantMap read(const QString &name) const
    {
        QFile f(path(name));
        if (!f.open(QIODevice::ReadOnly) && name == QLatin1String("client")) {
            f.setFileName(env(QStringLiteral("TVOS_DATA_DIR"), QStringLiteral("/usr/share/tvos")) + QStringLiteral("/youtube-client.json"));
            if (!f.open(QIODevice::ReadOnly))
                return {};
        }
        return f.isOpen() ? QJsonDocument::fromJson(f.readAll()).object().toVariantMap() : QVariantMap();
    }
    Q_INVOKABLE bool write(const QString &name, const QVariantMap &value) const
    {
        const QString file = path(name);
        if (value.isEmpty())
            return !QFile::exists(file) || QFile::remove(file);
        QDir().mkpath(QFileInfo(file).path());
        QSaveFile f(file);
        if (!f.open(QIODevice::WriteOnly))
            return false;
        f.setPermissions(QFile::ReadOwner | QFile::WriteOwner);
        f.write(QJsonDocument(QJsonObject::fromVariantMap(value)).toJson(QJsonDocument::Compact));
        return f.commit();
    }
    // Tests point the app at stand-ins with environment variables.
    Q_INVOKABLE static QString env(const QString &name, const QString &otherwise)
    {
        return qEnvironmentVariable(name.toLatin1().constData(), otherwise);
    }

signals:
    void profileChanged();

private:
    QString path(const QString &name) const
    {
        const QString state = env(QStringLiteral("TVOS_STATE_DIR"), QStringLiteral("/var/lib/tvos"));
        if (name == QLatin1String("client"))
            return state + QStringLiteral("/youtube-client.json");
        return state + QStringLiteral("/profiles/") + QFileInfo(m_profile).fileName() + QStringLiteral("/apps/youtube/") + name + QStringLiteral(".json");
    }
    QString m_profile = QStringLiteral("default");
};
