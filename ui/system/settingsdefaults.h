#pragma once
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

// Defaults from interfaces/settings-keys.json, for use before settingsd answers.
class SettingsDefaults : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QVariantMap values READ values CONSTANT)
public:
    QVariantMap values() const
    {
        QFile file(QStringLiteral(":/tvos/settings-keys.json"));
        if (!file.open(QIODevice::ReadOnly))
            return {};
        QVariantMap out;
        const QJsonObject keys = QJsonDocument::fromJson(file.readAll()).object();
        for (auto it = keys.begin(); it != keys.end(); ++it)
            out.insert(it.key(), it.value().toObject().value(QLatin1String("default")).toVariant());
        return out;
    }
};
