#include "TvApp.h"

int main(int argc, char **argv)
{
    tv::Options options;
    options.appId = QStringLiteral("tvos-settings");
    return tv::run(argc, argv, QStringLiteral("TV.SettingsApp"), QStringLiteral("Main"), options);
}
