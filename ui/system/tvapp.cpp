#include "TvApp.h"

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QFontDatabase>
#include <QGuiApplication>
#include <QKeyEvent>
#include <QQmlApplicationEngine>
#include <QQmlProperty>
#include <QQuickItem>
#include <QQuickWindow>
#include <QTimer>
#include <QtQml>
#include <malloc.h>
#include <memory>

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

// TVOS_TRACE=1 logs the focused item, the time from each key press to the next frame shown, and slow frames.
void trace(QQuickWindow *window)
{
    auto report = [window, last = std::make_shared<QString>()] {
        QQuickItem *item = window->activeFocusItem();
        QString name;
        for (QQuickItem *i = item; i && name.isEmpty(); i = i->parentItem())
            if (QQmlContext *context = qmlContext(i); context && context->isValid()) // not while its page is being deleted
                name = QQmlProperty(i, u"Accessible.name"_s, context).read().toString();
        const QString type = item ? QString::fromLatin1(item->metaObject()->className()).section(u'_', 0, 0) : u"none"_s;
        const QString line = window->title() + u'|' + type + u'|' + name;
        if (window->isActive() && line != *last)
            qInfo("trace focus %s", qPrintable(line));
        *last = window->isActive() ? line : QString();
    };
    QObject::connect(window, &QQuickWindow::activeFocusItemChanged, window, report, Qt::QueuedConnection);
    auto *poll = new QTimer(window); // the focused item's name can change too
    QObject::connect(poll, &QTimer::timeout, window, report);
    poll->start(40);
    struct State { QElapsedTimer key, frame; bool waiting = false, drawn = false; };
    auto state = std::make_shared<State>();
    class Keys : public QObject
    {
    public:
        Keys(std::shared_ptr<State> s, QObject *parent) : QObject(parent), s(std::move(s)) {}
        bool eventFilter(QObject *, QEvent *e) override
        {
            if (e->type() == QEvent::KeyPress && !s->waiting) { s->key.start(); s->waiting = true; }
            return false;
        }
        std::shared_ptr<State> s;
    };
    window->installEventFilter(new Keys(state, window));
    // Only a frame that began after the key counts as its answer.
    QObject::connect(window, &QQuickWindow::beforeSynchronizing, window, [state] { state->drawn = state->waiting; }, Qt::DirectConnection);
    QObject::connect(window, &QQuickWindow::frameSwapped, window, [state, window] {
        if (state->waiting && state->drawn) {
            qInfo("trace key-to-frame %.1f ms", state->key.nsecsElapsed() / 1e6);
            state->waiting = state->drawn = false;
        }
        const double gap = state->frame.isValid() ? state->frame.nsecsElapsed() / 1e6 : 0;
        if (gap > 0 && gap < 250)
            qInfo("trace frame %.1f ms %s", gap, qPrintable(window->title()));
        state->frame.start();
    });
}

class WindowTracer : public QObject
{
public:
    using QObject::QObject;
    bool eventFilter(QObject *target, QEvent *event) override
    {
        if (event->type() == QEvent::Show && target->isWindowType() && !target->property("tvTraced").toBool())
            if (auto *window = qobject_cast<QQuickWindow *>(target)) {
                window->setProperty("tvTraced", true);
                trace(window);
            }
        return false;
    }
};

} // namespace

int tv::run(int argc, char **argv, const QString &uri, const QString &type, const Options &options)
{
    // Give memory back after a menu or page closes: these apps stay open for weeks beside a browser.
    mallopt(M_ARENA_MAX, 2);
    mallopt(M_MMAP_THRESHOLD, 128 * 1024);
    mallopt(M_TRIM_THRESHOLD, 128 * 1024);
    qputenv("QT_WAYLAND_DISABLE_WINDOWDECORATION", "1");
    qputenv("QT_NO_XDG_DESKTOP_PORTAL", "1"); // the image has none; asking for it only delays the start and logs a warning
    QQuickWindow::setTextRenderType(QQuickWindow::QtTextRendering); // stays sharp when scaled
    QGuiApplication app(argc, argv);
    app.setApplicationName(options.appId);
    app.setDesktopFileName(options.appId);
    app.setQuitOnLastWindowClosed(options.quitOnLastWindowClosed);

    for (const char *file : {"Manrope-Medium.ttf", "Manrope-SemiBold.ttf", "Manrope-Bold.ttf", "Manrope-ExtraBold.ttf",
                             "Phosphor-Bold.ttf", "Phosphor-Fill.ttf", "CourierPrime-Regular.otf", "CourierPrime-Bold.otf"}) {
        if (QFontDatabase::addApplicationFont(u":/qt/qml/TV/UI/fonts/%1"_s.arg(QLatin1String(file))) < 0)
            qWarning("Could not load font %s", file);
    }
    QFont font(u"Manrope"_s);
    font.setWeight(QFont::Medium);
    app.setFont(font);

    KeyNormaliser keys;
    app.installEventFilter(&keys);
    WindowTracer tracer;
    if (qEnvironmentVariableIsSet("TVOS_TRACE"))
        app.installEventFilter(&tracer);

    QQmlApplicationEngine engine;
    if (options.setup)
        options.setup(engine);
    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app, [] { QCoreApplication::exit(1); },
                     Qt::QueuedConnection);
    engine.loadFromModule(uri, type);
    return app.exec();
}
