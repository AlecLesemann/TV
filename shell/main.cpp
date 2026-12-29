#include "TvApp.h"

int main(int argc, char **argv)
{
    tv::Options options;
    options.appId = QStringLiteral("tvos-shell");
    options.quitOnLastWindowClosed = false;
    return tv::run(argc, argv, QStringLiteral("TV.Shell"), QStringLiteral("Main"), options);
}
