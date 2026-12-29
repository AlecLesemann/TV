#pragma once
#include <QObject>
#include <QPointer>
#include <QQuickWindow>
#include <QVariant>
#include <QtQml/qqmlregistration.h>
#include <mpv/client.h>
#include <mpv/render_gl.h>

// One mpv instance that draws its picture behind the QML scene of `window`, without an intermediate copy.
class MpvPlayer : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QQuickWindow *window READ window WRITE setWindow NOTIFY windowChanged)
    Q_PROPERTY(double position READ position NOTIFY positionChanged)   // seconds
    Q_PROPERTY(double duration READ duration NOTIFY durationChanged)
    Q_PROPERTY(bool paused READ paused WRITE setPaused NOTIFY pausedChanged)
    Q_PROPERTY(bool loaded READ loaded NOTIFY loadedChanged)           // a file is open
    Q_PROPERTY(bool buffering READ buffering NOTIFY bufferingChanged)  // opening, or waiting for data
    Q_PROPERTY(QVariantList tracks READ tracks NOTIFY tracksChanged)   // {id, type, title, language, codec, selected, external}
    Q_PROPERTY(QVariantList chapters READ chapters NOTIFY chaptersChanged) // {title, time}
    Q_PROPERTY(QVariantMap video READ video NOTIFY videoChanged)       // {width, height, fps, codec, decoder}
    Q_PROPERTY(int dropped READ dropped NOTIFY droppedChanged)

public:
    explicit MpvPlayer(QObject *parent = nullptr);
    ~MpvPlayer() override;

    QQuickWindow *window() const { return m_window; }
    void setWindow(QQuickWindow *window);
    double position() const { return m_position; }
    double duration() const { return m_duration; }
    bool paused() const { return m_paused; }
    void setPaused(bool paused);
    bool loaded() const { return m_loaded; }
    bool buffering() const { return m_opening || m_waiting; }
    QVariantList tracks() const { return m_tracks; }
    QVariantList chapters() const { return m_chapters; }
    QVariantMap video() const { return m_video; }
    int dropped() const { return m_dropped; }

    // headers: object; subtitles: [{url, title, language}]; start in seconds.
    Q_INVOKABLE void load(const QString &url, const QVariantMap &headers, const QVariantList &subtitles, double start, bool picture);
    Q_INVOKABLE void stop();
    Q_INVOKABLE void seek(double seconds);
    Q_INVOKABLE void set(const QString &property, const QVariant &value);
    Q_INVOKABLE QVariant get(const QString &property) const;
    // "eng" or "en" to "English"
    Q_INVOKABLE static QString languageName(const QString &code);

signals:
    void windowChanged();
    void positionChanged();
    void durationChanged();
    void pausedChanged();
    void loadedChanged();
    void bufferingChanged();
    void tracksChanged();
    void chaptersChanged();
    void videoChanged();
    void droppedChanged();
    void started();                    // the first picture or sound of a new file
    void ended();                      // played to the end
    void failed(const QString &message);

private:
    void processEvents();
    void onProperty(const char *name, const mpv_node *node);
    void render();                     // render thread
    void rendererReady();
    void releaseRenderer();            // render thread
    int command(const QVariant &args);

    mpv_handle *m_mpv = nullptr;
    mpv_render_context *m_renderer = nullptr;
    QPointer<QQuickWindow> m_window;
    double m_position = 0, m_duration = 0;
    bool m_paused = false, m_loaded = false, m_opening = false, m_waiting = false;
    bool m_begun = false;                  // mpv has moved on to the file asked for
    QVariantList m_tracks, m_chapters, m_subtitles;
    QVariantMap m_video;
    int m_dropped = 0;
    bool m_canDraw = false;
    QString m_waitingUrl;
};
