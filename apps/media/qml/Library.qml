pragma Singleton
import QtQuick
import TV.System

// The media service, shared by all pages.
QtObject {
    id: root
    property var sources: []
    property bool ready: false
    signal changed()                       // items
    signal history()

    property DBusService service: DBusService {
        service: "Media1"
        onAvailableChanged: if (available) { root.loadSources(); root.changed(); root.history() }
        onSignalReceived: (name, args) => {
            if (name === "SourcesChanged") root.loadSources()
            else if (name === "LibraryChanged") settle.restart()
            else if (name === "HistoryChanged") root.history()
            else if (name === "LinkChanged") root.linked(args[0], args[1], args[2])
        }
    }
    signal linked(string link, string state, string detail)
    // Scanning reports many changes in a row.
    property Timer settle: Timer { id: settle; interval: 700; onTriggered: root.changed() }
    property DBusService apps: DBusService { service: "Apps1" }

    function loadSources() { service.json("Sources", [], (r, e) => { if (!e) sources = r || []; ready = true }) }
    function play(item, parent, more) {
        apps.call("Launch", [item.app || "player", Object.assign({media: item.id, parent: parent || ""}, more || {})], (r, e) => { if (e) console.warn("launch:", e.message) })
    }
    // Films and shows from a media server have upright posters, thumbnails of files are wide.
    function shape(item) {
        if (item.kind === "album" || item.kind === "track") return "square"
        const upright = item.kind === "movie" || item.kind === "show" || item.kind === "season"
        return upright && /^(plex|jellyfin)-/.test(item.source || "") ? "poster" : "wide"
    }
    function icon(item) {
        return ({track: "music-note", album: "vinyl-record", photo: "image", folder: "folder", person: "user", show: "television", season: "television", episode: "television"})[item.kind] || "film-strip"
    }
    function sourceIcon(kind) { return ({usb: "usb", smb: "network", nfs: "network", dlna: "broadcast", local: "television"})[kind] || "hard-drives" }
    function kindName(kind) { return ({usb: "USB drive", smb: "Network folder", nfs: "Network folder", dlna: "Media server", plex: "Plex", jellyfin: "Jellyfin", local: "This TV"})[kind] || kind }
    function progress(item) { return item.duration_ms > 0 && item.position_ms > 0 ? item.position_ms / item.duration_ms : 0 }
    function caption(item) {
        if (item.position_ms > 0 && item.duration_ms > 0) return Clock.duration(item.duration_ms - item.position_ms) + " left"
        if (item.subtitle) return item.subtitle
        if (item.children > 0) return item.children + (item.children === 1 ? " item" : " items")
        return item.duration_ms > 0 && item.kind !== "photo" ? Clock.duration(item.duration_ms) : ""
    }
}
