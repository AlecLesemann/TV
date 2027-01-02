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

// Small JSON files, readable by this user only. Names that begin with "shared-" belong to the TV and all four services;
// the others to the active profile and this service.
class Store : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QString profile MEMBER m_profile NOTIFY changed)
    Q_PROPERTY(QString service MEMBER m_service NOTIFY changed)

public:
    using QObject::QObject;

    Q_INVOKABLE QVariantMap read(const QString &name) const
    {
        QFile f(path(name));
        return f.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(f.readAll()).object().toVariantMap() : QVariantMap();
    }
    // An empty object deletes the file.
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
    Q_INVOKABLE static QString env(const QString &name, const QString &otherwise) { return qEnvironmentVariable(name.toLatin1().constData(), otherwise); }

signals:
    void changed();

private:
    QString path(const QString &name) const
    {
        const QString state = env(QStringLiteral("TVOS_STATE_DIR"), QStringLiteral("/var/lib/tvos")), file = QLatin1Char('/') + QFileInfo(name).fileName() + QStringLiteral(".json");
        if (name.startsWith(QLatin1String("shared-"))) return state + QStringLiteral("/stream") + file;
        return state + QStringLiteral("/profiles/") + QFileInfo(m_profile).fileName() + QStringLiteral("/apps/") + QFileInfo(m_service).fileName() + file;
    }
    QString m_profile = QStringLiteral("default"), m_service = QStringLiteral("netflix");
};
