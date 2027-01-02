#include "TvApp.h"
#include <QFontDatabase>

int main(int argc, char **argv)
{
    return tv::run(argc, argv, QStringLiteral("TV.YouTube"), QStringLiteral("Main"), {
        .appId = QStringLiteral("tvos-youtube"),
        .setup = [](QQmlApplicationEngine &) {
            for (const char *weight : {"Regular", "Medium", "Bold"})
                if (QFontDatabase::addApplicationFont(QStringLiteral(":/qt/qml/TV/YouTube/fonts/Roboto-%1.ttf").arg(QLatin1String(weight))) < 0) qWarning("Could not load Roboto %s", weight);
        }});
}
