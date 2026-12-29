#include "mpvplayer.h"

#include <QGuiApplication>
#include <QLocale>
#include <QOpenGLContext>
#include <QOpenGLFunctions>
#include <QtMath>
#include <cmath>
#include <cstring>

using namespace Qt::StringLiterals;

namespace {

// QVariant to mpv_node; the node owns its memory.
struct Node
{
    mpv_node n{};
    explicit Node(const QVariant &v) { fill(n, v); }
    ~Node() { free(n); }
    Q_DISABLE_COPY(Node)

    static char *dup(const QString &s) { return qstrdup(s.toUtf8().constData()); }
    static void fill(mpv_node &n, const QVariant &v)
    {
        switch (v.typeId()) {
        case QMetaType::Bool:
            n.format = MPV_FORMAT_FLAG;
            n.u.flag = v.toBool();
            break;
        case QMetaType::Int:
        case QMetaType::LongLong:
            n.format = MPV_FORMAT_INT64;
            n.u.int64 = v.toLongLong();
            break;
        case QMetaType::Double:
            // Every number from QML is a double, and mpv takes no doubles for whole numbers such as track ids.
            if (const double d = v.toDouble(); d == std::floor(d) && std::abs(d) < 1e15) {
                n.format = MPV_FORMAT_INT64;
                n.u.int64 = qint64(d);
            } else {
                n.format = MPV_FORMAT_DOUBLE;
                n.u.double_ = d;
            }
            break;
        case QMetaType::QStringList:
        case QMetaType::QVariantList: {
            const QVariantList list = v.toList();
            n.format = MPV_FORMAT_NODE_ARRAY;
            n.u.list = new mpv_node_list{};
            n.u.list->num = int(list.size());
            n.u.list->values = new mpv_node[size_t(list.size())]{};
            for (int i = 0; i < list.size(); ++i)
                fill(n.u.list->values[i], list[i]);
            break;
        }
        default:
            n.format = MPV_FORMAT_STRING;
            n.u.string = dup(v.toString());
        }
    }
    static void free(mpv_node &n)
    {
        if (n.format == MPV_FORMAT_STRING) {
            delete[] n.u.string;
        } else if (n.format == MPV_FORMAT_NODE_ARRAY) {
            for (int i = 0; i < n.u.list->num; ++i)
                free(n.u.list->values[i]);
            delete[] n.u.list->values;
            delete n.u.list;
        }
    }
};

QVariant toVariant(const mpv_node &n)
{
    switch (n.format) {
    case MPV_FORMAT_STRING: return QString::fromUtf8(n.u.string);
    case MPV_FORMAT_FLAG: return bool(n.u.flag);
    case MPV_FORMAT_INT64: return qlonglong(n.u.int64);
    case MPV_FORMAT_DOUBLE: return n.u.double_;
    case MPV_FORMAT_NODE_ARRAY: {
        QVariantList list;
        for (int i = 0; i < n.u.list->num; ++i)
            list.append(toVariant(n.u.list->values[i]));
        return list;
    }
    case MPV_FORMAT_NODE_MAP: {
        QVariantMap map;
        for (int i = 0; i < n.u.list->num; ++i)
            map.insert(QString::fromUtf8(n.u.list->keys[i]), toVariant(n.u.list->values[i]));
        return map;
    }
    default: return {};
    }
}

void *glAddress(void *, const char *name)
{
    auto *gl = QOpenGLContext::currentContext();
    return gl ? reinterpret_cast<void *>(gl->getProcAddress(name)) : nullptr;
}

const char *const kObserved[] = {"time-pos", "duration", "pause", "paused-for-cache", "track-list", "chapter-list",
                                 "video-params", "hwdec-current", "container-fps", "video-codec", "frame-drop-count",
                                 "decoder-frame-drop-count"};
} // namespace

MpvPlayer::MpvPlayer(QObject *parent) : QObject(parent), m_mpv(mpv_create())
{
    if (!m_mpv)
        qFatal("mpv could not start; is LC_NUMERIC set to C?");
    const std::pair<const char *, const char *> options[] = {
        // Nothing from outside may configure or script the player.
        {"config", "no"}, {"load-scripts", "no"}, {"ytdl", "no"}, {"osc", "no"}, {"osd-level", "0"}, {"terminal", "no"},
        {"input-default-bindings", "no"}, {"input-vo-keyboard", "no"}, {"access-references", "no"},
        // "fast" keeps scaling cheap on old integrated graphics; one better filter is affordable at 1080p.
        {"profile", "fast"}, {"scale", "catmull_rom"}, {"vo", "libmpv"}, {"hwdec", "vaapi"}, {"deinterlace", "auto"},
        // Late frames are dropped rather than letting the picture fall behind the sound.
        {"framedrop", "decoder+vo"}, {"vd-lavc-threads", "0"},
        {"ao", "pipewire,pulse,alsa,null"}, {"audio-client-name", "SmartTV Player"}, {"audio-channels", "auto-safe"}, {"gapless-audio", "weak"},
        {"idle", "yes"}, {"keep-open", "no"}, {"audio-display", "no"}, {"image-display-duration", "inf"},
        {"cache", "auto"}, {"demuxer-max-bytes", "64MiB"}, {"demuxer-max-back-bytes", "24MiB"}, {"network-timeout", "20"},
        {"sub-auto", "fuzzy"}, {"sub-font", "Inter"}, {"sub-font-size", "50"}, {"sub-bold", "yes"}, {"sub-outline-size", "2.5"}, {"sub-shadow-offset", "1"}, {"sub-margin-y", "54"},
    };
    for (const auto &[name, value] : options) {
        if (const int e = mpv_set_option_string(m_mpv, name, value); e < 0)
            qWarning("mpv option %s=%s: %s", name, value, mpv_error_string(e));
    }
    if (const QByteArray extra = qgetenv("TVOS_MPV_OPTIONS"); !extra.isEmpty()) { // tests: "ao=null,hwdec=no"
        for (const QByteArray &o : extra.split(',')) {
            const int at = int(o.indexOf('='));
            mpv_set_option_string(m_mpv, o.left(at).constData(), o.mid(at + 1).constData());
        }
    }
    mpv_request_log_messages(m_mpv, qEnvironmentVariableIsSet("TVOS_MPV_LOG") ? qgetenv("TVOS_MPV_LOG").constData() : "error");
    if (mpv_initialize(m_mpv) < 0)
        qFatal("mpv could not be initialised");
    for (const char *name : kObserved)
        mpv_observe_property(m_mpv, 0, name, MPV_FORMAT_NODE);
    mpv_set_wakeup_callback(
        m_mpv, [](void *self) { QMetaObject::invokeMethod(static_cast<MpvPlayer *>(self), &MpvPlayer::processEvents, Qt::QueuedConnection); }, this);
}

MpvPlayer::~MpvPlayer()
{
    mpv_set_wakeup_callback(m_mpv, nullptr, nullptr);
    // The window normally outlives this object long enough to have released the renderer already.
    if (m_renderer) {
        mpv_render_context_set_update_callback(m_renderer, nullptr, nullptr);
        mpv_render_context_free(m_renderer);
    }
    mpv_terminate_destroy(m_mpv);
}

void MpvPlayer::setWindow(QQuickWindow *window)
{
    if (m_window == window || m_window)
        return;
    m_window = window;
    connect(window, &QQuickWindow::beforeRenderPassRecording, this, &MpvPlayer::render, Qt::DirectConnection);
    connect(window, &QQuickWindow::sceneGraphInvalidated, this, &MpvPlayer::releaseRenderer, Qt::DirectConnection);
    connect(window, &QQuickWindow::frameSwapped, this, [this] { if (m_renderer) mpv_render_context_report_swap(m_renderer); }, Qt::DirectConnection);
    emit windowChanged();
}

void MpvPlayer::render()
{
    if (!m_renderer) {
        mpv_opengl_init_params gl{glAddress, nullptr};
        int advanced = 0;
        // Lets the graphics chip's decoder hand over frames without a copy.
        auto *wayland = qGuiApp->nativeInterface<QNativeInterface::QWaylandApplication>();
        void *display = wayland ? wayland->display() : nullptr;
        mpv_render_param params[] = {{MPV_RENDER_PARAM_API_TYPE, const_cast<char *>(MPV_RENDER_API_TYPE_OPENGL)},
                                     {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl},
                                     {MPV_RENDER_PARAM_ADVANCED_CONTROL, &advanced},
                                     {display ? MPV_RENDER_PARAM_WL_DISPLAY : MPV_RENDER_PARAM_INVALID, display},
                                     {MPV_RENDER_PARAM_INVALID, nullptr}};
        m_window->beginExternalCommands();
        const int e = mpv_render_context_create(&m_renderer, m_mpv, params);
        m_window->endExternalCommands();
        if (e < 0) {
            m_renderer = nullptr;
            qWarning("mpv cannot draw: %s", mpv_error_string(e));
            return;
        }
        QMetaObject::invokeMethod(this, &MpvPlayer::rendererReady, Qt::QueuedConnection);
        mpv_render_context_set_update_callback(
            m_renderer, [](void *w) { QMetaObject::invokeMethod(static_cast<QQuickWindow *>(w), &QQuickWindow::update, Qt::QueuedConnection); }, m_window.data());
    }
    mpv_render_context_update(m_renderer);
    m_window->beginExternalCommands();
    auto *f = QOpenGLContext::currentContext()->functions();
    // mpv expects OpenGL's initial state, and Qt leaves the state of its last draw call.
    for (GLenum c : {GL_BLEND, GL_DEPTH_TEST, GL_STENCIL_TEST, GL_SCISSOR_TEST, GL_CULL_FACE})
        f->glDisable(c);
    f->glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    f->glBlendFuncSeparate(GL_ONE, GL_ZERO, GL_ONE, GL_ZERO);
    GLint target = 0;
    f->glGetIntegerv(GL_FRAMEBUFFER_BINDING, &target);
    const QSize size = m_window->size() * m_window->effectiveDevicePixelRatio();
    mpv_opengl_fbo fbo{int(target), size.width(), size.height(), 0};
    int flip = 1, wait = 0;
    mpv_render_param params[] = {{MPV_RENDER_PARAM_OPENGL_FBO, &fbo},
                                 {MPV_RENDER_PARAM_FLIP_Y, &flip},
                                 {MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &wait},
                                 {MPV_RENDER_PARAM_INVALID, nullptr}};
    mpv_render_context_render(m_renderer, params);
    f->glBindFramebuffer(GL_FRAMEBUFFER, GLuint(target));
    m_window->endExternalCommands();
}

void MpvPlayer::releaseRenderer()
{
    if (!m_renderer)
        return;
    mpv_render_context_set_update_callback(m_renderer, nullptr, nullptr);
    mpv_render_context_free(m_renderer);
    m_renderer = nullptr;
}

int MpvPlayer::command(const QVariant &args)
{
    Node node(args);
    return mpv_command_node_async(m_mpv, 0, &node.n);
}

void MpvPlayer::load(const QString &url, const QVariantMap &headers, const QVariantList &subtitles, double start, bool picture)
{
    QVariantList fields;
    for (auto it = headers.cbegin(); it != headers.cend(); ++it)
        fields.append(it.key() + u": "_s + it.value().toString());
    set(u"http-header-fields"_s, fields);
    set(u"start"_s, start > 0 ? QString::number(start, 'f', 3) : u"none"_s);
    set(u"vid"_s, picture ? u"auto"_s : u"no"_s);
    set(u"aid"_s, u"auto"_s);
    set(u"sid"_s, u"auto"_s);
    set(u"speed"_s, 1.0);
    set(u"sub-delay"_s, 0.0);
    set(u"audio-delay"_s, 0.0);
    set(u"pause"_s, false);
    m_subtitles = subtitles;
    m_position = start;
    m_duration = 0;
    m_dropped = 0;
    m_opening = true;
    m_begun = false;
    emit positionChanged();
    emit durationChanged();
    emit droppedChanged();
    emit bufferingChanged();
    // Without a renderer mpv would give up on the picture and play only the sound.
    m_waitingUrl = picture && !m_canDraw ? url : QString();
    if (m_waitingUrl.isEmpty())
        command(QVariantList{u"loadfile"_s, url, u"replace"_s});
    else if (m_window)
        m_window->update();
}

void MpvPlayer::rendererReady()
{
    m_canDraw = true;
    if (!m_waitingUrl.isEmpty())
        command(QVariantList{u"loadfile"_s, std::exchange(m_waitingUrl, {}), u"replace"_s});
}

void MpvPlayer::stop() { m_waitingUrl.clear(); command(QVariantList{u"stop"_s}); }
void MpvPlayer::seek(double seconds)
{
    m_position = qMax(0.0, seconds);
    emit positionChanged();
    command(QVariantList{u"seek"_s, m_position, u"absolute"_s});
}
void MpvPlayer::setPaused(bool paused)
{
    set(u"pause"_s, paused);
    // At once, because the interface decides what to show from it.
    if (m_paused != paused) {
        m_paused = paused;
        emit pausedChanged();
    }
}

void MpvPlayer::set(const QString &property, const QVariant &value)
{
    QVariant v = value;
    if (v.metaType() == QMetaType::fromType<QJSValue>())
        v = v.value<QJSValue>().toVariant();
    Node node(v);
    if (const int e = mpv_set_property(m_mpv, property.toUtf8().constData(), MPV_FORMAT_NODE, &node.n); e < 0)
        qWarning("mpv %s: %s", qPrintable(property), mpv_error_string(e));
}

QVariant MpvPlayer::get(const QString &property) const
{
    mpv_node node;
    if (mpv_get_property(m_mpv, property.toUtf8().constData(), MPV_FORMAT_NODE, &node) < 0)
        return {};
    const QVariant v = toVariant(node);
    mpv_free_node_contents(&node);
    return v;
}

QString MpvPlayer::languageName(const QString &code)
{
    const QLocale::Language l = QLocale::codeToLanguage(code.section(u'-', 0, 0).toLower());
    return l == QLocale::AnyLanguage || l == QLocale::C ? code : QLocale::languageToString(l);
}

void MpvPlayer::processEvents()
{
    while (true) {
        const mpv_event *e = mpv_wait_event(m_mpv, 0);
        switch (e->event_id) {
        case MPV_EVENT_NONE:
            return;
        case MPV_EVENT_PROPERTY_CHANGE: {
            const auto *p = static_cast<mpv_event_property *>(e->data);
            onProperty(p->name, p->format == MPV_FORMAT_NODE ? static_cast<mpv_node *>(p->data) : nullptr);
            break;
        }
        case MPV_EVENT_FILE_LOADED:
            m_loaded = true;
            // mpv reports a property only when it differs, so a file as long as the one before may never announce it.
            m_duration = get(u"duration"_s).toDouble();
            emit durationChanged();
            emit loadedChanged();
            for (const QVariant &s : std::as_const(m_subtitles)) {
                const QVariantMap m = s.toMap();
                command(QVariantList{u"sub-add"_s, m[u"url"_s], u"auto"_s, m[u"title"_s], m[u"language"_s]});
            }
            break;
        case MPV_EVENT_START_FILE:
            m_begun = true;
            break;
        case MPV_EVENT_PLAYBACK_RESTART:
            if (m_opening && m_begun) {   // not a late one from the file before
                m_opening = false;
                emit bufferingChanged();
                emit started();
            }
            break;
        case MPV_EVENT_END_FILE: {
            const auto *end = static_cast<mpv_event_end_file *>(e->data);
            if (end->reason == MPV_END_FILE_REASON_STOP || end->reason == MPV_END_FILE_REASON_REDIRECT)
                break; // replaced by another file, or stopped on purpose
            const bool wasOpening = m_opening;
            m_opening = m_loaded = false;
            emit loadedChanged();
            emit bufferingChanged();
            // A file that opens but contains nothing playable also "ends".
            if (end->reason == MPV_END_FILE_REASON_EOF && !wasOpening)
                emit ended();
            else if (end->reason != MPV_END_FILE_REASON_QUIT)
                emit failed(end->error == MPV_ERROR_LOADING_FAILED      ? tr("The file or stream could not be opened.")
                            : end->error == MPV_ERROR_UNKNOWN_FORMAT ? tr("This file is damaged or in a format that this TV cannot play.")
                                                                     : tr("There is nothing in this file that this TV can play."));
            break;
        }
        case MPV_EVENT_LOG_MESSAGE: {
            const auto *m = static_cast<mpv_event_log_message *>(e->data);
            // Addresses can contain sign-in tokens.
            if (!strstr(m->text, "://") || qEnvironmentVariableIsSet("TVOS_MPV_LOG"))
                qInfo("mpv %s: %s", m->prefix, QByteArray(m->text).trimmed().constData());
            break;
        }
        default:
            break;
        }
    }
}

void MpvPlayer::onProperty(const char *name, const mpv_node *node)
{
    const QVariant v = node ? toVariant(*node) : QVariant();
    const auto is = [name](const char *other) { return std::strcmp(name, other) == 0; };
    if (is("time-pos")) {
        if (v.isNull() || m_opening || qAbs(v.toDouble() - m_position) < 0.05)
            return;
        m_position = v.toDouble();
        emit positionChanged();
    } else if (is("duration")) {
        m_duration = v.toDouble();
        emit durationChanged();
    } else if (is("pause")) {
        if (m_paused != v.toBool()) {
            m_paused = v.toBool();
            emit pausedChanged();
        }
    } else if (is("paused-for-cache")) {
        m_waiting = v.toBool();
        emit bufferingChanged();
    } else if (is("track-list")) {
        m_tracks.clear();
        for (const QVariant &t : v.toList()) {
            const QVariantMap m = t.toMap();
            if (m[u"albumart"_s].toBool())
                continue;
            m_tracks.append(QVariantMap{{u"id"_s, m[u"id"_s]}, {u"type"_s, m[u"type"_s]}, {u"title"_s, m[u"title"_s].toString()},
                                        {u"language"_s, m[u"lang"_s].toString()}, {u"codec"_s, m[u"codec"_s].toString()},
                                        {u"channels"_s, m[u"demux-channel-count"_s].toInt()}, {u"selected"_s, m[u"selected"_s].toBool()},
                                        {u"forced"_s, m[u"forced"_s].toBool()}, {u"external"_s, m[u"external"_s].toBool()}});
        }
        emit tracksChanged();
    } else if (is("chapter-list")) {
        m_chapters.clear();
        for (const QVariant &c : v.toList()) {
            const QVariantMap m = c.toMap();
            m_chapters.append(QVariantMap{{u"title"_s, m[u"title"_s].toString()}, {u"time"_s, m[u"time"_s].toDouble()}});
        }
        emit chaptersChanged();
    } else if (is("frame-drop-count") || is("decoder-frame-drop-count")) {
        const int n = get(u"frame-drop-count"_s).toInt() + get(u"decoder-frame-drop-count"_s).toInt();
        if (n != m_dropped) {
            m_dropped = n;
            emit droppedChanged();
        }
    } else {
        if (is("video-params")) {
            m_video[u"width"_s] = v.toMap()[u"w"_s].toInt();
            m_video[u"height"_s] = v.toMap()[u"h"_s].toInt();
        } else {
            m_video[is("hwdec-current") ? u"decoder"_s : is("container-fps") ? u"fps"_s : u"codec"_s] = v;
        }
        emit videoChanged();
    }
}
