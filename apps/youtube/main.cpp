#include "TvApp.h"

int main(int argc, char **argv)
{
    return tv::run(argc, argv, QStringLiteral("TV.YouTube"), QStringLiteral("Main"), {.appId = QStringLiteral("tvos-youtube")});
}
