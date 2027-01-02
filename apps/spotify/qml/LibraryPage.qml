import QtQuick
import TV.System
import TV.UI
import TV.Spotify

// Everything saved, one kind at a time, loaded as you scroll.
FocusScope {
    id: root
    required property var app
    property string kind: "playlists"
    property var items: []
    property var next: 0
    property bool more: true
    property bool loading: false
    property string problem
    property int _round: 0
    readonly property var kinds: [{id: "playlists", text: "Playlists"}, {id: "albums", text: "Albums"}, {id: "artists", text: "Artists"}, {id: "shows", text: "Podcasts"}]

    function load(fresh) {
        if (fresh) { _round++; items = kind === "playlists" ? [Spot.likedSongs] : []; next = 0; more = true; loading = false; problem = "" }
        if (loading || !more) return
        const mine = _round
        loading = true
        Spot.library(kind, next, (v, e, again, at) => {
            if (!root || mine !== _round) return
            loading = false
            if (e) { problem = e.message; more = false; return }
            const known = {}
            for (const i of items) known[i.uri] = true
            items = items.concat(v.filter(i => !known[i.uri]))
            more = again; next = at
        })
    }
    onKindChanged: { grid.currentIndex = 0; load(true) }
    Component.onCompleted: load(true)
    Connections { target: Spot; function onLibraryRevisionChanged() { root.load(true) } }

    Backdrop { anchors.fill: parent; tint: "#1f5a3a"; dimming: 0.45 }
    Row {
        id: tabs
        x: Theme.marginX; y: Theme.marginY
        spacing: 20
        readonly property int chosen: root.kinds.findIndex(k => k.id === root.kind)
        Keys.onDownPressed: grid.forceActiveFocus()
        Repeater {
            id: buttons
            model: root.kinds
            TvButton {
                required property int index
                required property var modelData
                text: modelData.text
                checked: root.kind === modelData.id
                onActivated: root.kind = modelData.id
                Keys.onLeftPressed: event => { if (index) buttons.itemAt(index - 1).forceActiveFocus(); else event.accepted = false }
                Keys.onRightPressed: if (index < buttons.count - 1) buttons.itemAt(index + 1).forceActiveFocus()
            }
        }
    }
    GridView {
        id: grid
        anchors { fill: parent; topMargin: 160; leftMargin: Theme.marginX - 24; rightMargin: Theme.marginX - 24 }
        focus: true
        clip: true
        cellWidth: Math.floor((width - 20) / 6)
        cellHeight: cellWidth - 28 + 20 + Theme.caption * 2.6 + 34
        model: KeyedModel { items: root.items }
        cacheBuffer: 800
        preferredHighlightBegin: 20
        preferredHighlightEnd: height - 60
        highlightRangeMode: GridView.ApplyRange
        highlightMoveDuration: Theme.normal
        boundsBehavior: Flickable.StopAtBounds
        header: Item { height: 20 }
        footer: Item { height: 60 }
        onCurrentIndexChanged: if (currentIndex > count - 18) Qt.callLater(root.load, false)
        // Left from the first column leads to the rail, not to the row above.
        keyNavigationEnabled: false
        Keys.onLeftPressed: event => { if (currentIndex % 6) moveCurrentIndexLeft(); else event.accepted = false }
        Keys.onRightPressed: moveCurrentIndexRight()
        Keys.onUpPressed: if (currentIndex < 6) buttons.itemAt(tabs.chosen).forceActiveFocus(); else moveCurrentIndexUp()
        Keys.onDownPressed: moveCurrentIndexDown()
        onActiveFocusChanged: if (activeFocus && currentItem) currentItem.forceActiveFocus()
        onCurrentItemChanged: if (activeFocus && currentItem) currentItem.forceActiveFocus()
        delegate: FocusScope {
            id: cell
            required property int index
            required property var modelData
            width: grid.cellWidth; height: grid.cellHeight
            z: GridView.isCurrentItem ? 1 : 0
            SpotCard {
                x: 24
                width: parent.width - 28
                focus: true
                item: cell.modelData
                onActiveFocusChanged: if (activeFocus) grid.currentIndex = cell.index
                onActivated: root.app.open(item)
                onMenuRequested: root.app.menu(item)
            }
        }
    }
    Spinner { anchors.centerIn: grid; visible: root.loading && !root.items.length }
    TvText { anchors.centerIn: grid; width: 1000; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WordWrap; muted: true; visible: !root.loading && !root.items.length; text: root.problem || "Nothing saved here yet." }
}
