#pragma once
#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QRandomGenerator>
#include <QSaveFile>
#include <QVariant>
#include <QtQml/qqmlregistration.h>

// Small JSON files, readable by this user only. "keys" holds the Spotify client ID and the player's key and is shared by
// all profiles; everything else belongs to `profile`. An empty object deletes the file.
class Store : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QString profile MEMBER m_profile NOTIFY profileChanged)
    Q_PROPERTY(QString folder READ folder NOTIFY profileChanged)

public:
    using QObject::QObject;

    // The website used to keep its browser profile in apps/spotify, so this app has a folder inside it.
    QString folder() const { return state() + QStringLiteral("/profiles/") + QFileInfo(m_profile).fileName() + QStringLiteral("/apps/spotify/tv"); }

    Q_INVOKABLE QVariantMap read(const QString &name) const
    {
        QFile f(path(name));
        return f.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(f.readAll()).object().toVariantMap() : QVariantMap();
    }
    Q_INVOKABLE bool write(const QString &name, const QVariantMap &value) const
    {
        const QString file = path(name);
        if (value.isEmpty()) return !QFile::exists(file) || QFile::remove(file);
        QDir().mkpath(QFileInfo(file).path());
        QSaveFile f(file);
        if (!f.open(QIODevice::WriteOnly)) return false;
        f.setPermissions(QFile::ReadOwner | QFile::WriteOwner);
        f.write(QJsonDocument(QJsonObject::fromVariantMap(value)).toJson(QJsonDocument::Compact));
        return f.commit();
    }
    // Tests point the app at stand-ins with environment variables.
    Q_INVOKABLE static QString env(const QString &name, const QString &otherwise) { return qEnvironmentVariable(name.toLatin1().constData(), otherwise); }

    // For PKCE, which replaces a client secret: 43 random characters, and the hash that Spotify sees first.
    Q_INVOKABLE static QString random()
    {
        quint32 r[8];
        QRandomGenerator::system()->fillRange(r);
        return base64(QByteArray(reinterpret_cast<const char *>(r), sizeof r));
    }
    Q_INVOKABLE static QString challenge(const QString &verifier) { return base64(QCryptographicHash::hash(verifier.toLatin1(), QCryptographicHash::Sha256)); }

signals:
    void profileChanged();

private:
    static QString base64(const QByteArray &b) { return QString::fromLatin1(b.toBase64(QByteArray::Base64UrlEncoding | QByteArray::OmitTrailingEquals)); }
    static QString state() { return env(QStringLiteral("TVOS_STATE_DIR"), QStringLiteral("/var/lib/tvos")); }
    QString path(const QString &name) const { return name == QLatin1String("keys") ? state() + QStringLiteral("/spotify-keys.json") : folder() + u'/' + name + QStringLiteral(".json"); }
    QString m_profile = QStringLiteral("default");
};
