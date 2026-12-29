#include "TvApp.h"

int main(int argc, char **argv)
{
    return tv::run(argc, argv, QStringLiteral("TV.Media"), QStringLiteral("Main"), {.appId = QStringLiteral("tvos-media")});
}
