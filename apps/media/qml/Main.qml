import QtQuick
import TV.System
import TV.UI

// Launched with {"media": id} for a folder, show, season or album, {"page": "sources"}, or nothing for the library.
TvWindow {
    id: root
    title: "Library"

    function open(options) {
        while (stack.depth > 1) stack.pop()
        if (options.page === "sources") stack.push(sourcesPage)
        else if (options.media) {
            Library.service.json("Get", [options.media], (item, error) => {
                if (error) problem.ask("This is no longer in your library", error.message, ["OK"])
                else show(item)
            })
        }
    }
    // Opens a container, or plays an item from the list it was chosen in.
    function show(item, parent) {
        if (item.playable) { Library.play(item, parent); return }
        if (item.kind === "show" || item.kind === "season") stack.push(showPage, {item: item})
        else if (item.kind === "album") stack.push(albumPage, {item: item})
        else stack.push(gridPage, {item: item})
    }

    PageStack {
        id: stack
        anchors.fill: parent
        focus: true
        initial: Component { HomePage { app: root } }
        onExitRequested: Qt.quit()
    }
    Component { id: gridPage; GridPage { app: root } }
    Component { id: showPage; ShowPage { app: root } }
    Component { id: albumPage; AlbumPage { app: root } }
    Component { id: sourcesPage; SourcesPage {} }
    function openSources() { stack.push(sourcesPage) }

    Dialog { id: problem }
    // Options for one item: Menu button or holding OK.
    Dialog {
        id: options
        onChosen: (i, o) => o.run()
    }
    function menu(item, parent) {
        const o = []
        if (item.playable && item.position_ms > 0) o.push({text: "Resume", icon: "play", run: () => Library.play(item, parent)})
        if (item.playable) o.push({text: item.position_ms > 0 ? "Play from the start" : "Play", icon: item.position_ms > 0 ? "arrow-counter-clockwise" : "play", run: () => Library.play(item, parent, {restart: true})})
        else o.push({text: "Open", icon: "folder-open", run: () => show(item)})
        if (item.last_played > 0) o.push({text: "Remove from history", icon: "eye-slash", run: () => Library.service.call("Forget", [item.id])})
        options.ask(item.title, item.overview || item.subtitle || "", o)
    }

    DBusService {
        service: "Apps1"
        onSignalReceived: (name, args) => {
            if (name !== "OptionsReceived" || args[0] !== "media") return
            try { root.open(JSON.parse(args[1])) } catch (e) { console.warn("options:", e) }
        }
    }
    Component.onCompleted: {
        const at = Application.arguments.indexOf("--options")
        if (at < 0) return
        try { open(JSON.parse(Application.arguments[at + 1])) } catch (e) { console.warn("--options:", e) }
    }
}
