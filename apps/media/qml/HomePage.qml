import QtQuick
import TV.System
import TV.UI

FocusScope {
    id: root
    required property var app
    property var rows: []                  // {title, items, parent, more}
    property bool loaded: false
    property var here: null
    readonly property bool empty: loaded && rows.length === 0

    function reload() {
        const s = Library.service
        s.json("Browse", ["", 0, 100], (top, error) => {
            if (error) return
            const found = {}
            let left = 1
            const done = () => {
                if (--left > 0) return
                const next = []
                if (found.resume && found.resume.length) next.push({title: "Continue watching", items: found.resume, parent: ""})
                for (const c of top.items) if (c.id.startsWith("cat:") && found[c.id]) next.push({title: c.title, items: found[c.id].items, parent: c.id, more: found[c.id].total > found[c.id].items.length ? c : null})
                const places = top.items.filter(i => i.id.startsWith("src:"))
                if (places.length) next.push({title: "Places", items: places, parent: ""})
                if (JSON.stringify(next) !== JSON.stringify(rows)) rows = next
                loaded = true
            }
            s.json("ContinueWatching", [20], (r, e) => { found.resume = e ? [] : r; done() })
            for (const c of top.items) {
                if (!c.id.startsWith("cat:")) continue
                left++
                s.json("Browse", [c.id, 0, 20], (r, e) => { if (!e && r.items.length) found[c.id] = r; done() })
            }
        })
    }
    Component.onCompleted: reload()
    Connections {
        target: Library
        function onChanged() { root.reload() }
        function onHistory() { root.reload() }
        function onSourcesChanged() { root.reload() }
    }

    Backdrop {
        anchors.fill: parent
        tint: root.here ? Theme.colorFor(root.here.title) : "#24407a"
        image: root.here && root.here.kind !== "photo" ? root.here.backdrop || "" : ""
        dimming: 0.35
    }
    TvText { id: heading; x: Theme.marginX; y: Theme.marginY; kind: "title"; text: "Library"; opacity: list.contentY > 20 ? 0 : 1; Behavior on opacity { NumberAnimation { duration: Theme.normal } } }
    TvButton {
        id: places
        anchors { right: parent.right; rightMargin: Theme.marginX; verticalCenter: heading.verticalCenter }
        icon: "hard-drives"
        text: "Places"
        opacity: heading.opacity
        visible: !root.empty
        onActivated: root.app.openSources()
        Keys.onDownPressed: list.forceActiveFocus()
    }
    // Rows are kept when the content changes, so that the focus stays where it was.
    ListView {
        id: list
        anchors { fill: parent; topMargin: 170 }
        focus: true
        visible: !root.empty
        model: root.rows.length
        spacing: 40
        cacheBuffer: 1200
        keyNavigationEnabled: true
        preferredHighlightBegin: 0
        preferredHighlightEnd: 480
        highlightRangeMode: ListView.ApplyRange
        highlightMoveDuration: Theme.normal
        footer: Item { height: 80 }
        Keys.onUpPressed: event => { if (currentIndex <= 0) places.forceActiveFocus(); else event.accepted = false }
        delegate: ContentRow {
            id: row
            required property int index
            readonly property var entry: root.rows[index] || ({title: "", items: []})
            readonly property string shape: entry.items.length ? Library.shape(entry.items[0]) : "wide"
            readonly property int cards: entry.items.length + (entry.more ? 1 : 0)
            width: root.width      // not list.width: ContentRow has its own `list`
            title: entry.title
            itemHeight: (shape === "square" ? 260 : shape === "poster" ? 330 : 216) + 20 + Theme.caption * 2.6
            model: cards
            delegate: MediaCard {
                id: card
                required property int index
                readonly property bool isMore: index >= row.entry.items.length
                item: isMore ? null : row.entry.items[index]
                shape: row.shape
                title: isMore ? "See all" : item ? item.title : ""
                icon: isMore ? "arrow-right" : item && item.id.startsWith("src:") ? Library.sourceIcon(item.source.split("-")[0]) : item ? Library.icon(item) : ""
                onActivated: root.app.show(isMore ? row.entry.more : item, row.entry.parent)
                onMenuRequested: root.app.menu(item, row.entry.parent)
                onFocusedChanged: if (focused) root.here = item
            }
        }
    }
    EmptyState {
        anchors.centerIn: parent
        visible: root.empty
        enabled: visible
        icon: "film-reel"
        title: "Nothing here yet"
        message: "Plug in a USB drive with films, music or photos, or connect a network folder, Plex or Jellyfin."
        action: "Add a place"
        onActivated: root.app.openSources()
        onVisibleChanged: if (visible && root.activeFocus) forceActiveFocus()
    }
    Spinner { anchors.centerIn: parent; visible: !root.loaded }
}
