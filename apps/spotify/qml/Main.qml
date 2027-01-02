import QtQuick
import TV.System
import TV.UI
import TV.Spotify

// Launched with nothing, or with {"url": an open.spotify.com address} for a search, album, playlist, artist or show.
// Leaving while music plays goes to the home screen and lets it play on.
TvWindow {
    id: root
    title: "Spotify"
    property bool foreground: true
    property var _options: null
    readonly property bool setUp: Spot.hasKeys && Spot.signedIn
    readonly property bool usable: setUp && Player.paired
    property bool entered: false           // stays on the screens when the player restarts
    onUsableChanged: if (usable) { entered = true; if (_options) { const o = _options; _options = null; Qt.callLater(() => openOptions(o)) } }
    onSetUpChanged: { if (setUp) Player.start(); else { Player.stop(); entered = false } }

    SetupLink {
        id: link
        // A moment longer than needed, so that the page on the phone hears that it is done.
        active: Spot.ready && (!root.setUp || linger.running)
        state: ({keys: Spot.hasKeys, client: !!Spot.keys.client, signedIn: Spot.signedIn, url: Spot.authorizeUrl, problem: Spot.signInProblem})
        onReceived: v => {
            if (v.callback !== undefined) { if (Spot.hasKeys) Spot.finishSignIn(v.callback) }
            else if (v.player !== undefined) { linger.restart(); Spot.signInProblem = Spot.setKeys(v.client, v.player) }
        }
    }
    Timer { id: linger; interval: 8000 }
    Connections { target: Spot; function onSignedInChanged() { if (Spot.signedIn && link.active) linger.restart() } }

    Loader {
        id: screen
        anchors.fill: parent
        focus: true
        Keys.onPressed: event => { event.accepted = root.mediaKey(event) }
        sourceComponent: !Spot.ready ? null : !root.setUp ? setup : !root.entered ? pair : browse
        onLoaded: item.forceActiveFocus()
    }
    Spinner { anchors.centerIn: parent; visible: !Spot.ready }
    Component { id: setup; SetupPage { address: link.address; onLeave: Qt.quit() } }
    Component { id: pair; PairPage { onLeave: Qt.quit() } }
    Component {
        id: browse
        PageStack {
            id: stack
            property Item sections: null
            function openSection(name, text) { while (depth > 1) pop(); sections.show(name, text) }
            initial: Component { Sections { app: root; Component.onCompleted: stack.sections = this } }
            onExitRequested: root.exit()
        }
    }
    Component { id: tracksPage; TracksPage { app: root } }
    Component { id: artistPage; ArtistPage { app: root } }
    Component { id: nowPage; NowPlaying { app: root } }

    // ---- Opening things ----

    property bool nowShown: false
    function open(item, list) {
        if (item.kind === "artist") screen.item.push(artistPage, {item: item})
        else if (item.kind === "track" || item.kind === "episode") { Player.playIn(list || [item], list ? list.findIndex(i => i.uri === item.uri) : 0, ""); showNow() }
        else screen.item.push(tracksPage, {item: item})
    }
    function showNow() { if (!nowShown && screen.item.push) screen.item.push(nowPage) }
    function menu(item) {
        const o = []
        if (item.kind === "track" || item.kind === "episode") {
            o.push({text: "Play", icon: "play", run: () => open(item)}, {text: "Add to queue", icon: "queue", run: () => { Player.send("add_to_queue", {uri: item.uri}); toast.show("Added to the queue") }})
            if (item.album && item.album.id && item.kind === "track") o.push({text: "Go to the album", icon: "vinyl-record", run: () => Spot.one("album", item.album.id, (a, e) => { if (a) open(a) })})
        } else {
            o.push({text: "Open", icon: "folder-open", run: () => open(item)})
            if (item.uri) o.push({text: "Play", icon: "play", run: () => { Player.play(item.uri, false); showNow() }}, {text: "Shuffle", icon: "shuffle", run: () => { Player.play(item.uri, true); showNow() }})
        }
        for (const a of (item.kind === "artist" ? [] : item.artists).slice(0, 2)) if (a.id) o.push({text: "Go to " + a.name, icon: "user", run: () => Spot.one("artist", a.id, (x, e) => { if (x) open(x) })})
        if (!item.uri) return choices.ask(item.title, item.subtitle, o)
        Spot.isSaved(item.uri, (on, e) => {
            if (!e) o.push({text: on ? "Remove from your library" : "Save to your library", icon: "heart", run: () => Spot.save(item.uri, !on, e => toast.show(e ? e.message : on ? "Removed from your library" : "Saved to your library"))})
            choices.ask(item.title, item.subtitle, o)
        })
    }
    function openOptions(o) {
        if (!usable) { _options = o; return }
        const m = /^https:\/\/open\.spotify\.com\/(?:intl-\w+\/)?(search|album|playlist|artist|show|track)\/([^?#\/]+)/.exec(o.url || "")
        if (!m) return
        if (m[1] === "search") screen.item.openSection("search", decodeURIComponent(m[2].replace(/\+/g, " ")))
        else Spot.one(m[1], m[2], (item, e) => { if (item) open(item); else toast.show(e ? e.message : "Spotify does not have this any more.") })
    }
    function exit() { if (Player.playing) apps.call("GoHome"); else Qt.quit() }

    // The remote's own music keys work on every screen: the pages pass them here.
    function mediaKey(event) {
        if (!usable) return false
        switch (event.key) {
        case Qt.Key_MediaTogglePlayPause: case Qt.Key_MediaPlay: case Qt.Key_MediaPause: if (!event.isAutoRepeat) Player.toggle(); return true
        case Qt.Key_MediaStop: Player.pause(); return true
        case Qt.Key_MediaNext: if (!event.isAutoRepeat) Player.next(); return true
        case Qt.Key_MediaPrevious: if (!event.isAutoRepeat) Player.previous(); return true
        case Qt.Key_AudioForward: Player.seek(Player.position + 10000); return true
        case Qt.Key_AudioRewind: Player.seek(Player.position - 10000); return true
        }
        return false
    }

    Dialog { id: choices; onChosen: (i, o) => o.run() }
    Rectangle {
        id: toast
        function show(text) { words.text = text; opacity = 1; gone.restart() }
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: Theme.marginY }
        width: Math.min(words.implicitWidth, 1500) + 64; height: 80; radius: Theme.pill(80)
        color: Theme.bgRaised
        border { width: 1; color: Theme.line }
        opacity: 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        TvText { id: words; anchors.centerIn: parent; width: Math.min(implicitWidth, 1500) }
        Timer { id: gone; interval: 4500; onTriggered: toast.opacity = 0 }
    }
    Connections {
        target: Player
        function onNoticeChanged() { if (Player.notice) toast.show(Player.notice) }
        function onProblemChanged() { if (Player.problem && root.entered) toast.show(Player.problem) }
        // Another account was chosen, or the player lost its sign-in.
        function onKnownChanged() { if (Player.known && !Player.paired) root.entered = false }
        function onPairedChanged() { if (!Player.paired && Player.known) root.entered = false }
    }

    // ---- The rest of the TV ----

    DBusService {
        id: apps
        service: "Apps1"
        onSignalReceived: (name, args) => {
            if (name === "OptionsReceived" && args[0] === "spotify") { try { root.openOptions(JSON.parse(args[1])) } catch (e) { console.warn("options:", e) } }
            else if (name === "ForegroundChanged") {
                root.foreground = args[0] === "spotify"
                // Music plays on behind the home screen and the settings, but not under another app's sound.
                if (args[0] && args[0] !== "spotify" && args[0] !== "settings") Player.pause()
            }
        }
    }
    // Out of sight and silent for a while: give the memory back.
    Timer { interval: 900000; running: !root.foreground && !Player.playing; onTriggered: Qt.quit() }
    DBusService { id: power; service: "Power1"; onAvailableChanged: { inhibitor.cookie = -1; inhibitor.update() } }
    QtObject {
        id: inhibitor
        property int cookie: -1
        property bool asked: false
        readonly property bool wanted: Player.playing
        onWantedChanged: update()
        function update() {
            if (!power.available || asked) return
            if (wanted && cookie < 0) {
                asked = true
                power.call("Inhibit", ["Spotify", "Playing music"], (c, e) => { asked = false; cookie = e ? -1 : c; if (!e) update() })
            } else if (!wanted && cookie >= 0) { power.call("Release", [cookie]); cookie = -1 }
        }
    }
    Component.onCompleted: {
        const at = Application.arguments.indexOf("--options")
        if (at < 0) return
        try { openOptions(JSON.parse(Application.arguments[at + 1])) } catch (e) { console.warn("--options:", e) }
    }
}
