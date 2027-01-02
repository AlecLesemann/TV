import QtQuick

RowsPage {
    id: root
    property var _found: ({})
    emptyText: "What you watch on this TV, your playlists and the videos you like appear here."
    function compose() {
        const next = []
        const add = (id, title, items) => { if (items && items.length) next.push({id: id, title: title, items: items}) }
        add("history", "Watched on this TV", Tube.history.slice(0, 40))
        add("playlists", "Your playlists", _found.playlists)
        add("liked", "Videos you liked", _found.liked)
        rows = next
    }
    function load() {
        problem = ""
        loading = true
        let left = 2
        const done = name => (v, e) => { if (!root) return; if (e) problem = e.message; else _found[name] = v; compose(); if (--left === 0) loading = false }
        Tube.playlists(done("playlists"))
        Tube.liked(done("liked"))
    }
    Component.onCompleted: load()
    onRetry: load()
    Connections { target: Tube; function onHistoryChanged() { if (!root.app.watching && !root.loading) root.compose() } }
    Connections { target: root.app; function onWatchingChanged() { if (!root.app.watching) root.compose() } }
}
