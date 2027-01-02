#include <QTemporaryDir>
#include <QtQuickTest>

int main(int argc, char **argv)
{
    QTemporaryDir state;
    qputenv("TVOS_STATE_DIR", state.path().toUtf8());
    qputenv("TVOS_DATA_DIR", state.path().toUtf8() + "/image");
    qputenv("TVOS_YOUTUBE_CLIENT", state.path().toUtf8() + "/given.json");
    qputenv("TVOS_YOUTUBE_API", "http://127.0.0.1:47899/v3");
    qputenv("TVOS_YOUTUBE_OAUTH", "http://127.0.0.1:47899/oauth");
    qputenv("DBUS_SESSION_BUS_ADDRESS", "unix:path=/nonexistent");
    qputenv("QT_QPA_PLATFORM", "offscreen");
    return quick_test_main(argc, argv, "youtube-data", nullptr);
}
