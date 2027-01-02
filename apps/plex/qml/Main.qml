import QtQuick
import TV.System
import TV.UI
import TV.Plex

// Launched with nothing, or with {"media": id} for a film, show, season, album or folder.
TvWindow {
    id: root
    title: "Plex"
    property var _options: null
    readonly property var servers: Library.sources.filter(s => s.kind === "plex")
    readonly property var server: servers.find(s => s.id === Settings.values["plex.server"]) || servers.find(s => s.available) || servers[0] || null
    readonly property string serverId: server ? server.id : ""

    Loader {
        id: screen
        anchors.fill: parent
        focus: true
        sourceComponent: !Library.ready ? null : root.serverId ? browse : welcome
        onLoaded: { item.forceActiveFocus(); if (root._options && root.serverId) { const o = root._options; root._options = null; Qt.callLater(() => root.openOptions(o)) } }
    }
    Spinner { anchors.centerIn: parent; visible: !Library.ready }
    Component { id: welcome; WelcomePage { onConnect: link.start(); onLeave: Qt.quit() } }
    Component {
        id: browse
        PageStack {
            id: stack
            initial: Component { Sections { app: root } }
            onExitRequested: Qt.quit()
        }
    }
    Component { id: itemPage; ItemPage { app: root } }
    Component { id: gridPage; GridPage { app: root } }
    Component { id: showPage; ShowPage { app: root } }
    Component { id: albumPage; AlbumPage { app: root } }
    LinkFlow { id: link; onConnected: screen.forceActiveFocus() }
    function connectServer() { link.start() }

    // ---- Opening things ----

    // Films get a page of their own. `direct` starts them at once, for what is already being watched.
    function show(item, parent, direct) {
        if (item.kind === "movie" && !direct || item.kind === "show") screen.item.push(itemPage, {item: item})
        else if (item.playable) Library.play(item, parent)
        else if (item.kind === "season") episodes(item)
        else if (item.kind === "album") screen.item.push(albumPage, {item: item})
        else if (item.kind !== "person" || /:a\./.test(item.id)) screen.item.push(gridPage, {item: item})
    }
    function episodes(item) { screen.item.push(showPage, {item: item}) }
    function setWatched(item, on) {
        Library.service.call("SetWatched", [item.id, on], (r, e) => toast.show(e ? e.message : on ? "Marked as watched" : "Marked as not watched"))
    }
    function menu(item, parent) {
        const o = [], started = item.position_ms > 0
        if (item.playable) o.push({text: started ? "Resume" : "Play", icon: "play", run: () => Library.play(item, parent)})
        if (item.playable && started) o.push({text: "Play from the start", icon: "arrow-counter-clockwise", run: () => Library.play(item, parent, {restart: true})})
        if (item.kind === "movie") o.push({text: "About this film", icon: "info", run: () => show(item)})
        else if (!item.playable) o.push({text: "Open", icon: "folder-open", run: () => show(item)})
        if (item.kind === "episode" && item.parent) o.push({text: "All episodes", icon: "list-bullets", run: () => open(item.parent)})
        if (["movie", "episode", "show", "season"].indexOf(item.kind) >= 0) o.push({text: item.watched ? "Mark as not watched" : "Mark as watched", icon: item.watched ? "eye-slash" : "check-circle", run: () => setWatched(item, !item.watched)})
        if (o.length) options.ask(item.title, item.overview || item.subtitle || "", o)
    }
    function open(id) { Library.service.json("Get", [id], (item, e) => { if (e) toast.show(e.message); else show(item) }) }
    function openOptions(o) {
        if (!o.media) return
        if (!screen.item || !screen.item.push) { _options = o; return }
        screen.item.popToFirst()
        open(o.media)
    }

    Dialog { id: options; onChosen: (i, o) => o.run() }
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

    DBusService {
        service: "Apps1"
        onSignalReceived: (name, args) => {
            if (name !== "OptionsReceived" || args[0] !== "plex") return
            try { root.openOptions(JSON.parse(args[1])) } catch (e) { console.warn("options:", e) }
        }
    }
    Component.onCompleted: {
        const at = Application.arguments.indexOf("--options")
        if (at < 0) return
        try { openOptions(JSON.parse(Application.arguments[at + 1])) } catch (e) { console.warn("--options:", e) }
    }
}
