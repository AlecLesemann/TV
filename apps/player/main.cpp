#include "TvApp.h"
#include <QQuickWindow>
#include <QSurfaceFormat>
#include <clocale>

int main(int argc, char **argv)
{
    // mpv draws straight into the window, so both must use OpenGL. Version 3.3 is complete on 4th generation Intel graphics.
    QSurfaceFormat format;
    format.setVersion(3, 3);
    format.setProfile(QSurfaceFormat::CoreProfile);
    // Without these Wayland may choose 16-bit colour.
    format.setRedBufferSize(8);
    format.setGreenBufferSize(8);
    format.setBlueBufferSize(8);
    format.setAlphaBufferSize(0);
    QSurfaceFormat::setDefaultFormat(format);
    QQuickWindow::setGraphicsApi(QSGRendererInterface::OpenGL);
    tv::Options options;
    options.appId = QStringLiteral("tvos-player");
    // mpv refuses to start unless numbers are written with a point; QGuiApplication sets the locale.
    options.setup = [](QQmlApplicationEngine &) { std::setlocale(LC_NUMERIC, "C"); };
    return tv::run(argc, argv, QStringLiteral("TV.Player"), QStringLiteral("Main"), options);
}
