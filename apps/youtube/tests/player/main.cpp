// Commands as JSON lines on standard input go to the page; its events come out as JSON lines.
#include "playerlink.h"
#include <QCoreApplication>
#include <QSocketNotifier>
#include <cstdio>
#include <iostream>
#include <string>

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    PlayerLink link;
    const auto say = [](const QVariantMap &m) { puts(QJsonDocument(QJsonObject::fromVariantMap(m)).toJson(QJsonDocument::Compact).constData()); fflush(stdout); };
    QObject::connect(&link, &PlayerLink::received, say);
    QObject::connect(&link, &PlayerLink::connectedChanged, [&] { say({{"type", "connected"}, {"on", link.connected()}}); });
    QSocketNotifier in(0, QSocketNotifier::Read);
    QObject::connect(&in, &QSocketNotifier::activated, [&] {
        std::string line;
        if (!std::getline(std::cin, line)) return app.quit();
        link.send(QJsonDocument::fromJson(QByteArray::fromStdString(line)).object().toVariantMap());
    });
    say({{"type", "listening"}});
    return app.exec();
}
