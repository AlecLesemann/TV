#pragma once
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QRegularExpression>
#include <QSaveFile>
#include <QVariant>
#include <QtQml/qqmlregistration.h>

// Small JSON files, readable by this user only. `profile` is the active TV profile, so sign-ins stay apart.
//   Store.read("account") -> object        Store.write("account", object)        an empty object deletes the file
// "client" is the Google API client, with an optional API key, and is shared by all profiles. It can also come from the file named by
// TVOS_YOUTUBE_CLIENT or from /usr/share/tvos, as {id, secret} or exactly as Google Cloud gives it.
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
        QVariantMap found = load(path(name));
        if (name == QLatin1String("client")) {
            if (found.isEmpty()) found = load(env(QStringLiteral("TVOS_YOUTUBE_CLIENT"), {}));
            if (found.isEmpty()) found = load(env(QStringLiteral("TVOS_DATA_DIR"), QStringLiteral("/usr/share/tvos")) + QStringLiteral("/youtube-client.json"));
        }
        return found;
    }
    // Whether Google could have made these. Refuses text that only holds the place of a secret, such as PASTE-THE-SECRET-HERE.
    Q_INVOKABLE static bool goodClient(const QString &id, const QString &secret)
    {
        static const QRegularExpression ids(QStringLiteral("^[A-Za-z0-9_-]+\\.apps\\.googleusercontent\\.com$")), secrets(QStringLiteral("^[A-Za-z0-9_-]{10,200}$"));
        static const QRegularExpression placeholder(QStringLiteral("^(paste|your)|secret-here$"), QRegularExpression::CaseInsensitiveOption);
        return ids.match(id).hasMatch() && secrets.match(secret).hasMatch() && !placeholder.match(secret).hasMatch();
    }
    Q_INVOKABLE static bool goodKey(const QString &key)
    {
        static const QRegularExpression keys(QStringLiteral("^[A-Za-z0-9._-]{30,200}$"));
        return keys.match(key.trimmed()).hasMatch() && !key.contains(QLatin1String("apps.googleusercontent.com"));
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
    static QVariantMap load(const QString &file)
    {
        QFile f(file);
        return !file.isEmpty() && f.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(f.readAll()).object().toVariantMap() : QVariantMap();
    }
    QString path(const QString &name) const
    {
        const QString state = env(QStringLiteral("TVOS_STATE_DIR"), QStringLiteral("/var/lib/tvos"));
        if (name == QLatin1String("client"))
            return state + QStringLiteral("/youtube-client.json");
        return state + QStringLiteral("/profiles/") + QFileInfo(m_profile).fileName() + QStringLiteral("/apps/youtube/") + name + QStringLiteral(".json");
    }
    QString m_profile = QStringLiteral("default");
};
