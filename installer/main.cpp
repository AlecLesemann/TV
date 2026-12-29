#include "TvApp.h"

int main(int argc, char **argv)
{
    tv::Options options;
    options.appId = QStringLiteral("tvos-installer");
    return tv::run(argc, argv, QStringLiteral("TV.Installer"), QStringLiteral("Main"), options);
}
