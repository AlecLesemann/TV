import QtQuick
import TV.Spotify

RowsPage {
    id: root
    property var _found: ({})
    readonly property var _order: [["recent", "Recently played"], ["playlists", "Your playlists"], ["topTracks", "On repeat lately"], ["topArtists", "Your favourite artists"], ["albums", "Albums you saved"], ["shows", "Your podcasts"]]
    function compose() { rows = _order.filter(o => (_found[o[0]] || []).length).map(o => ({id: o[0], title: o[1], items: _found[o[0]].slice(0, 20)})) }
    // Rows appear together: one that came later would push the focused one down. After a while, show what there is.
    Timer { id: late; interval: 4000; onTriggered: root.compose() }
    function load() {
        problem = ""; loading = true
        late.restart()
        let left = _order.length
        const done = name => (v, e) => { if (!root || typeof root.compose !== "function") return; if (e) problem = e.message; if (!e || v.length) _found[name] = v; if (--left === 0) { late.stop(); compose(); loading = false } else if (!late.running) compose() }
        Spot.recent(done("recent")); Spot.topTracks(done("topTracks")); Spot.topArtists(done("topArtists"))
        for (const k of ["playlists", "albums", "shows"]) Spot.library(k, 0, done(k))
    }
    Component.onCompleted: load()
    onRetry: load()
    Connections { target: Spot; function onLibraryRevisionChanged() { root.load() } }
}
