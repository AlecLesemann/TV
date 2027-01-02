import QtQuick

RowsPage {
    id: root
    property var _found: ({})
    property var _asked: 0
    emptyText: "Subscribe to channels or search for something to watch."
    function compose() {
        const next = []
        const add = (id, title, items) => { if (items && items.length) next.push({id: id, title: title, items: items}) }
        add("resume", "Continue watching", Tube.unfinished.slice(0, 20))
        add("newest", "New from your subscriptions", _found.newest)
        add("popular", "Popular now", _found.popular)
        add("liked", "Videos you liked", _found.liked)
        rows = next
    }
    // Rows appear together: one that came later would push the focused one down. After a while, show what there is.
    Timer { id: late; interval: 4000; onTriggered: root.compose() }
    function load() {
        problem = ""
        loading = true
        late.restart()
        let left = 3
        const done = name => (v, e) => { if (!root) return; if (e) problem = e.message; else _found[name] = v; if (--left === 0) { late.stop(); compose(); loading = false } else if (!late.running) compose() }
        Tube.newest(done("newest"))
        Tube.popular(done("popular"))
        Tube.liked(done("liked"))
    }
    Component.onCompleted: load()
    onRetry: load()
    Connections { target: Tube; function onHistoryChanged() { if (!root.app.watching && !root.loading) root.compose() } }
    Connections { target: root.app; function onWatchingChanged() { if (!root.app.watching) root.compose() } }
}
