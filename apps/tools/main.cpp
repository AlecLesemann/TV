#include "TvApp.h"

int main(int argc, char **argv)
{
    tv::Options options;
    options.appId = QStringLiteral("tvos-tools");
    return tv::run(argc, argv, QStringLiteral("TV.Tools"), QStringLiteral("Main"), options);
}
