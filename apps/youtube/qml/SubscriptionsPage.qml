import QtQuick

RowsPage {
    id: root
    emptyTitle: "No subscriptions yet"
    emptyText: "Channels you subscribe to on YouTube appear here."
    function load() {
        problem = ""
        loading = true
        Tube.subscriptions((channels, e) => {
            if (!root) return
            if (e) problem = e.message
            const first = channels.length ? [{id: "channels", title: "Your channels", items: channels}] : []
            rows = first
            Tube.newest((v, e) => {
                if (!root) return
                // Three rows, so that down is never far.
                const size = 16, out = []
                for (let i = 0; i < v.length; i += size) out.push({id: "new" + i, title: i ? "Earlier" : "Latest videos", items: v.slice(i, i + size)})
                rows = first.concat(out)
                loading = false
            })
        })
    }
    Component.onCompleted: load()
    onRetry: load()
}
