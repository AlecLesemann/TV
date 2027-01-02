import QtQuick
import TV.System
import TV.UI
import TV.Player

// Opens what it is launched with: {"media": id, "parent": list it was opened from, "restart": true} or {"url", "title"}.
TvWindow {
    id: root
    color: "black"
    Binding { target: Theme; property: "overPictures"; value: true }
    title: "Player"
    property var playback: null            // Media1.Playback
    readonly property var item: playback ? playback.item : null
    readonly property bool isPhoto: !!item && item.kind === "photo"
    readonly property bool isMusic: !!item && item.kind === "track"
    readonly property bool isVideo: !!item && !isPhoto && !isMusic
    property string parentList: ""
    property var queue: []
    property int index: 0
    property bool shuffle: false
    property bool repeat: false
    property bool foreground: true
    property bool opening: true
    property int _request: 0
    readonly property bool active: isPhoto ? photos.slideshow : !!item && !mpv.paused && mpv.loaded

    // ---- opening ----

    function open(options) {
        if (options.url) {
            play({item: {id: "", kind: options.kind || "video", title: options.title || options.url.split("/").pop(), subtitle: ""},
                  url: options.url, headers: {}, subtitles: [], queue: [], index: 0, warning: ""}, 0)
        } else if (options.media) {
            parentList = options.parent || ""
            shuffle = options.shuffle === true
            openId(options.media, options.restart === true, true)
        } else if (!playback) {
            fail("Nothing to play", "Choose something from the library.")
        }
    }
    // `fresh`: chosen by the viewer rather than next in the queue.
    property bool finished: false          // and told so already
    function finishAndNext() { report("finished"); finished = true; next() }
    function openId(id, restart, fresh) {
        if (!finished) report("stopped")
        finished = false
        const request = ++_request
        opening = true
        media.json("Playback", [id, parentList], (p, error) => {
            if (request !== _request) return
            if (error) {
                fail("This can't be played", error.name === "Unavailable" ? "The media service is not running." : error.message)
                return
            }
            if (fresh) {
                queue = p.queue
                if (shuffle) queue = [id].concat(shuffled(p.queue.filter(x => x !== id)))
            } else if (queue.indexOf(id) < 0) queue = p.queue
            index = Math.max(0, queue.indexOf(id))
            const start = restart || p.item.kind === "track" ? 0 : (p.item.position_ms || 0) / 1000
            if (p.warning && fresh) {
                heavy.pending = () => play(p, start)
                heavy.ask("This may not play smoothly", p.warning, ["Play anyway", "Go back"])
            } else play(p, start)
        })
    }
    function play(p, start) {
        playback = p
        opening = false
        problem.shown = false
        lastReport = 0
        for (const v of [video, music, photos]) v.focus = false
        if (isPhoto) {
            mpv.stop()
            photos.show(p)
            photos.forceActiveFocus()
            return
        }
        video.reset(start)
        mpv.load(p.url, p.headers || {}, p.subtitles || [], start, !isMusic)
        ;(isMusic ? music : video).forceActiveFocus()
    }
    function shuffled(list) {
        const v = list.slice()
        for (let i = v.length - 1; i > 0; i--) { const j = Math.floor(Math.random() * (i + 1)); [v[i], v[j]] = [v[j], v[i]] }
        return v
    }
    readonly property bool hasNext: index + 1 < queue.length || (repeat && queue.length > 1)
    readonly property bool hasPrevious: index > 0
    function next() { if (hasNext) openId(queue[(index + 1) % queue.length], !isVideo, false) }
    function previous() {
        if (!isPhoto && (mpv.position > 5 || !hasPrevious)) mpv.seek(0)
        else if (hasPrevious) openId(queue[index - 1], true, false)
    }
    function fail(title, message) {
        opening = false
        problem.title = title
        problem.message = message
        problem.shown = true
        problem.forceActiveFocus()
    }
    function leave() {
        report("stopped")
        // Give the report time to leave before the process ends.
        root.visible = false
        Qt.callLater(() => quit.start())
    }
    Timer { id: quit; interval: 120; onTriggered: Qt.quit() }

    // ---- telling the library ----

    property real lastReport: 0
    function report(state) {
        if (!item || !item.id || isPhoto || (state !== "finished" && mpv.duration <= 0)) return
        lastReport = Date.now()
        media.call("ReportProgress", [item.id, Math.round((state === "finished" ? mpv.duration : mpv.position) * 1000), Math.round(mpv.duration * 1000), state])
    }
    Timer { interval: 1000; repeat: true; running: root.active && !root.isPhoto; onTriggered: if (Date.now() - root.lastReport > 9000) root.report("playing") }

    DBusService { id: media; service: "Media1" }
    DBusService {
        id: apps
        service: "Apps1"
        onSignalReceived: (name, args) => {
            if (name === "OptionsReceived" && args[0] === "player") {
                try { root.open(JSON.parse(args[1])) } catch (e) { console.warn("options:", e) }
            } else if (name === "ForegroundChanged") {
                root.foreground = args[0] === "player"
                if (root.foreground) return
                // Music plays on behind the home screen, everything else stops.
                if (!(root.isMusic && args[0] === "")) mpv.paused = true
                photos.slideshow = false
            }
        }
    }
    // Keeps the screensaver and sleep away while something plays.
    DBusService { id: power; service: "Power1"; onAvailableChanged: { inhibitor.cookie = -1; inhibitor.update() } }
    QtObject {
        id: inhibitor
        property int cookie: -1
        property bool asked: false
        readonly property bool wanted: root.active
        onWantedChanged: update()
        function update() {
            if (!power.available || asked) return
            if (wanted && cookie < 0) {
                asked = true
                power.call("Inhibit", ["Player", "Playing media"], (c, e) => { asked = false; cookie = e ? -1 : c; if (!e) update() })
            } else if (!wanted && cookie >= 0) { power.call("Release", [cookie]); cookie = -1 }
        }
    }

    // ---- playback ----

    MpvPlayer {
        id: mpv
        window: root
        onStarted: { root.applyTracks(); root.report("playing") }
        onPausedChanged: if (loaded && root.item && !root.isPhoto) root.report(paused ? "paused" : "playing")
        onEnded: {
            root.report("finished")
            if (root.isMusic) { if (root.hasNext) root.next(); else root.leave() }
            else power.call("VideoEnded", [], (sleeping, e) => { if (!e && sleeping || !video.upNext()) root.leave() })
        }
        onFailed: message => {
            // One bad song must not stop the album.
            if (root.isMusic && root.index + 1 < root.queue.length) { root.next(); return }
            root.fail("This can't be played", message)
        }
    }
    // Viewer preferences, applied live.
    readonly property var prefs: Settings.values
    Binding { target: root; property: "_subSize"; value: Number(root.prefs["subtitles.size"]) || 100 }
    property real _subSize: 100
    on_SubSizeChanged: mpv.set("sub-scale", _subSize / 100)
    readonly property bool surround: prefs["audio.passthrough"] === true
    onSurroundChanged: mpv.set("audio-spdif", surround ? "ac3,eac3,dts,dts-hd,truehd" : "")
    function applyTracks() {
        if (!isVideo) return
        const pick = (type, language) => language ? mpv.tracks.find(t => t.type === type && sameLanguage(t.language, language)) : undefined
        const audio = pick("audio", prefs["audio.language"])
        if (audio && !audio.selected) mpv.set("aid", audio.id)
        const subs = mpv.tracks.filter(t => t.type === "sub")
        if (prefs["subtitles.enabled"] === true) {
            const s = pick("sub", prefs["subtitles.language"]) || subs.find(t => t.selected) || subs[0]
            if (s) mpv.set("sid", s.id)
        } else {
            // Forced subtitles translate only foreign dialogue, so they stay on.
            const heard = mpv.tracks.find(t => t.type === "audio" && t.selected)
            const forced = subs.find(t => t.forced && (!heard || sameLanguage(t.language, heard.language)))
            mpv.set("sid", forced ? forced.id : "no")
        }
    }
    function sameLanguage(a, b) { return !!a && mpv.languageName(a) === mpv.languageName(b) }

    VideoView {
        id: video
        anchors.fill: parent
        visible: root.isVideo
        enabled: root.isVideo
        player: mpv
        app: root
    }
    MusicView {
        id: music
        anchors.fill: parent
        visible: root.isMusic
        enabled: root.isMusic
        player: mpv
        app: root
        media: media
    }
    PhotoView {
        id: photos
        anchors.fill: parent
        visible: root.isPhoto
        enabled: root.isPhoto
        player: mpv
        app: root
    }
    Spinner {
        anchors.centerIn: parent
        size: 96
        // Not for a moment's wait.
        property bool wanted: root.opening || (mpv.buffering && !root.isPhoto && !root.isMusic)
        visible: wanted && late.done && !problem.shown
        onWantedChanged: { late.done = false; if (wanted) late.restart() }
        Timer { id: late; property bool done: false; interval: 400; running: true; onTriggered: done = true }
    }
    Rectangle {
        id: problem
        property bool shown: false
        property alias title: text.title
        property alias message: text.message
        anchors.fill: parent
        color: Theme.bg
        visible: shown
        enabled: shown
        focus: shown
        Keys.onBackPressed: root.leave()
        EmptyState { id: text; focus: true; anchors.centerIn: parent; icon: "warning-circle"; action: "Go back"; onActivated: root.leave() }
        onActiveFocusChanged: if (activeFocus) text.forceActiveFocus()
    }
    Dialog {
        id: heavy
        property var pending: null
        onChosen: i => { if (i === 0) pending(); else if (root.playback) root.opening = false; else root.leave() }
        onDismissed: if (!root.playback) root.leave()
    }
    // Before anything is open, Back must still work.
    Item {
        focus: true
        Keys.onBackPressed: root.leave()
    }

    Component.onCompleted: {
        const at = Application.arguments.indexOf("--options")
        let options = {}
        try { options = at > 0 ? JSON.parse(Application.arguments[at + 1]) : {} } catch (e) { console.warn("--options:", e) }
        open(options)
    }
}
