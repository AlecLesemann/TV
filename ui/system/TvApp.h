#pragma once
#include <QString>
#include <functional>

class QQmlApplicationEngine;

namespace tv {

struct Options
{
    QString appId;                                    // Wayland app_id, for example "tvos-settings"
    std::function<void(QQmlApplicationEngine &)> setup; // before QML loads
    bool quitOnLastWindowClosed = true;
};

// Runs a TV application whose root object (a TvWindow) is type `type` of QML module `uri`.
// Escape and the remote's Back button both arrive in QML as Key_Back.
int run(int argc, char **argv, const QString &uri, const QString &type, const Options &options = {});

} // namespace tv
