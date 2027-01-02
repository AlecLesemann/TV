#include "TvApp.h"

// tvos-stream SERVICE [--options JSON]      SERVICE is an app id from qml/services.js
int main(int argc, char **argv)
{
    const QString service = argc > 1 ? QString::fromLocal8Bit(argv[1]) : QStringLiteral("netflix");
    return tv::run(argc, argv, QStringLiteral("TV.Stream"), QStringLiteral("Main"), {.appId = QStringLiteral("tvos-") + service});
}
