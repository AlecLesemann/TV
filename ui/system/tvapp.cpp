#include "TvApp.h"

#include <QCoreApplication>
#include <QFontDatabase>
#include <QGuiApplication>
#include <QKeyEvent>
#include <QQmlApplicationEngine>
#include <QQuickWindow>
#include <QtQml>

Q_IMPORT_QML_PLUGIN(TV_UIPlugin)
Q_IMPORT_QML_PLUGIN(TV_SystemPlugin)

using namespace Qt::StringLiterals;

namespace {

class KeyNormaliser : public QObject
{
public:
    using QObject::QObject;

    bool eventFilter(QObject *target, QEvent *event) override
    {
        if ((event->type() != QEvent::KeyPress && event->type() != QEvent::KeyRelease) || !target->isWindowType())
            return false;
        auto *key = static_cast<QKeyEvent *>(event);
        int to = 0;
        if (key->key() == Qt::Key_Escape)
            to = Qt::Key_Back;
        else if (key->key() == Qt::Key_Enter || key->key() == Qt::Key_Select)
            to = Qt::Key_Return;
        if (!to)
            return false;
        QKeyEvent mapped(key->type(), to, key->modifiers(), QString(), key->isAutoRepeat(), key->count());
        QCoreApplication::sendEvent(target, &mapped);
        return true;
    }
};

} // namespace

int tv::run(int argc, char **argv, const QString &uri, const QString &type, const Options &options)
{
    qputenv("QT_WAYLAND_DISABLE_WINDOWDECORATION", "1");
    QQuickWindow::setTextRenderType(QQuickWindow::QtTextRendering); // stays sharp when scaled
    QGuiApplication app(argc, argv);
    app.setApplicationName(options.appId);
    app.setDesktopFileName(options.appId);
    app.setQuitOnLastWindowClosed(options.quitOnLastWindowClosed);

    for (const char *file : {"Manrope-Medium", "Manrope-SemiBold", "Manrope-Bold", "Manrope-ExtraBold",
                             "Phosphor-Bold", "Phosphor-Fill"}) {
        if (QFontDatabase::addApplicationFont(u":/qt/qml/TV/UI/fonts/%1.ttf"_s.arg(QLatin1String(file))) < 0)
            qWarning("Could not load font %s", file);
    }
    QFont font(u"Manrope"_s);
    font.setWeight(QFont::Medium);
    app.setFont(font);

    KeyNormaliser keys;
    app.installEventFilter(&keys);

    QQmlApplicationEngine engine;
    if (options.setup)
        options.setup(engine);
    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app, [] { QCoreApplication::exit(1); },
                     Qt::QueuedConnection);
    engine.loadFromModule(uri, type);
    return app.exec();
}
