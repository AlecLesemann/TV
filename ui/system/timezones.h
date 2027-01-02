#pragma once
#include <ctime>
#include <QDateTime>
#include <QObject>
#include <QTimeZone>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

// Time zones to choose from, and formatting in a given zone. The TV's own /etc is read-only, so the interface follows
// the system.timezone setting itself.
class TimeZones : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
public:
    // [{id, name, offset}] from west to east, a readable selection rather than every historical zone.
    Q_INVOKABLE QVariantList list() const
    {
        static const struct { const char *id, *name; } zones[] = {
            {"Pacific/Honolulu", "Hawaii"}, {"America/Anchorage", "Alaska"}, {"America/Vancouver", "Vancouver, Pacific"},
            {"America/Los_Angeles", "Los Angeles, Pacific"}, {"America/Whitehorse", "Whitehorse, Yukon"},
            {"America/Phoenix", "Phoenix, Arizona"}, {"America/Edmonton", "Edmonton and Calgary, Mountain"},
            {"America/Denver", "Denver, Mountain"}, {"America/Regina", "Regina, Saskatchewan"},
            {"America/Winnipeg", "Winnipeg, Central"}, {"America/Chicago", "Chicago, Central"},
            {"America/Mexico_City", "Mexico City"}, {"America/Toronto", "Toronto and Montreal, Eastern"},
            {"America/New_York", "New York, Eastern"}, {"America/Bogota", "Bogota and Lima"},
            {"America/Halifax", "Halifax, Atlantic"}, {"America/St_Johns", "St. John's, Newfoundland"},
            {"America/Sao_Paulo", "Sao Paulo"}, {"America/Argentina/Buenos_Aires", "Buenos Aires"},
            {"Atlantic/Reykjavik", "Reykjavik"}, {"Europe/London", "London and Dublin"}, {"Europe/Lisbon", "Lisbon"},
            {"Europe/Paris", "Paris, Berlin and Rome"}, {"Europe/Warsaw", "Warsaw and Prague"},
            {"Africa/Lagos", "Lagos"}, {"Europe/Athens", "Athens and Helsinki"}, {"Europe/Kyiv", "Kyiv"},
            {"Africa/Cairo", "Cairo"}, {"Africa/Johannesburg", "Johannesburg"}, {"Asia/Jerusalem", "Jerusalem"},
            {"Europe/Istanbul", "Istanbul"}, {"Africa/Nairobi", "Nairobi"}, {"Asia/Riyadh", "Riyadh"},
            {"Asia/Tehran", "Tehran"}, {"Asia/Dubai", "Dubai"}, {"Asia/Karachi", "Karachi"},
            {"Asia/Kolkata", "Mumbai and Delhi"}, {"Asia/Dhaka", "Dhaka"}, {"Asia/Bangkok", "Bangkok and Hanoi"},
            {"Asia/Jakarta", "Jakarta"}, {"Asia/Shanghai", "Beijing and Shanghai"}, {"Asia/Hong_Kong", "Hong Kong"},
            {"Asia/Manila", "Manila"}, {"Asia/Singapore", "Singapore"}, {"Australia/Perth", "Perth"},
            {"Asia/Tokyo", "Tokyo"}, {"Asia/Seoul", "Seoul"}, {"Australia/Brisbane", "Brisbane"},
            {"Australia/Sydney", "Sydney and Melbourne"}, {"Pacific/Auckland", "Auckland"}};
        const QDateTime now = QDateTime::currentDateTimeUtc();
        QVariantList out;
        for (const auto &z : zones) {
            const QTimeZone zone(z.id);
            if (zone.isValid())
                out.append(QVariantMap{{QStringLiteral("id"), QString::fromLatin1(z.id)},
                                       {QStringLiteral("name"), QString::fromLatin1(z.name)},
                                       {QStringLiteral("offset"), zone.offsetFromUtc(now)}});
        }
        std::stable_sort(out.begin(), out.end(), [](const QVariant &a, const QVariant &b) {
            return a.toMap().value(QStringLiteral("offset")).toInt() < b.toMap().value(QStringLiteral("offset")).toInt();
        });
        return out;
    }
    // Makes `id` this program's local time, so that JavaScript dates have the viewer's days and hours.
    Q_INVOKABLE void use(const QString &id) const
    {
        if (!QTimeZone(id.toLatin1()).isValid() || qgetenv("TZ") == id.toLatin1()) return;
        qputenv("TZ", id.toLatin1());
        tzset();
    }
    // Formats a time in zone `id`, or in local time when the zone is unknown.
    Q_INVOKABLE QString format(const QDateTime &time, const QString &id, const QString &pattern) const
    {
        const QTimeZone zone(id.toLatin1());
        return QLocale(QLocale::English, QLocale::UnitedStates).toString(zone.isValid() ? time.toTimeZone(zone) : time.toLocalTime(), pattern);
    }
};
