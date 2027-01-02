import QtQuick
import TV.UI

// Everything inside one folder or category. Only the parts on screen are loaded.
FocusScope {
    id: root
    required property var app
    required property var item
    property bool embedded: false          // below buttons of another page, without a title, and Left and Up lead out
    property string emptyText: "There are no videos, music or photos in this folder."
    property int total: -1
    property string error
    property var pages: ({})               // page number to items
    property var asked: ({})
    property int revision: 0
    readonly property int size: 60
    property string shape: "wide"

    function at(i) { revision; const p = pages[Math.floor(i / size)]; return p ? p[i % size] || null : null }
    function need(n) {
        if (asked[n]) return
        asked[n] = true
        Library.service.json("Browse", [item.id, n * size, size], (r, e) => {
            if (e) { asked[n] = false; if (total < 0) { total = 0; error = e.message } return }
            if (n === 0 && r.items.length) shape = Library.shape(r.items[0])
            pages[n] = r.items
            revision++
            error = ""
            if (total !== r.total) { const keep = grid.currentIndex; total = r.total; grid.currentIndex = Math.max(0, Math.min(keep, total - 1)) }
        })
    }
    function reload() { asked = {}; const shown = Math.floor(Math.max(0, grid.currentIndex) / size); need(shown); if (shown) need(0) }
    Component.onCompleted: need(0)
    Connections { target: Library; function onChanged() { root.reload() } function onHistory() { root.reload() } }

    Backdrop { anchors.fill: parent; tint: Theme.colorFor(root.item.title); dimming: 0.5 }
    TvText { x: Theme.marginX; y: Theme.marginY; width: parent.width - 2 * x - 400; kind: "title"; text: root.item.title; visible: !root.embedded; opacity: grid.contentY > 20 ? 0 : 1; Behavior on opacity { NumberAnimation { duration: Theme.normal } } }
    TvText {
        anchors { right: parent.right; rightMargin: Theme.marginX }
        y: Theme.marginY + 18
        muted: true
        text: root.total > 0 ? (grid.currentIndex + 1) + " of " + root.total : ""
    }
    GridView {
        id: grid
        readonly property int columns: root.shape === "poster" ? 7 : root.shape === "square" ? 6 : 4
        anchors { fill: parent; topMargin: 160; leftMargin: Theme.marginX - 14 - room; rightMargin: Theme.marginX - 14 - room }
        readonly property int room: root.embedded ? 12 : 0   // for the focus ring, which clipping would cut
        focus: true
        clip: root.embedded
        // Keys at the edges lead out instead of to the row above or below.
        keyNavigationEnabled: !root.embedded
        Keys.onLeftPressed: event => { if (!keyNavigationEnabled && currentIndex % columns) moveCurrentIndexLeft(); else event.accepted = false }
        Keys.onRightPressed: event => { if (!keyNavigationEnabled) moveCurrentIndexRight(); else event.accepted = false }
        Keys.onUpPressed: event => { if (!keyNavigationEnabled && currentIndex >= columns) moveCurrentIndexUp(); else event.accepted = false }
        Keys.onDownPressed: event => { if (!keyNavigationEnabled) moveCurrentIndexDown(); else event.accepted = false }
        cellWidth: Math.floor((width - 2 * room) / columns)
        cellHeight: (cellWidth - 28) * (root.shape === "poster" ? 1.5 : root.shape === "square" ? 1 : 9 / 16) + 20 + Theme.caption * 2.6 + 34
        model: Math.max(0, root.total)
        cacheBuffer: 800
        preferredHighlightBegin: 20
        preferredHighlightEnd: height - 60
        highlightRangeMode: GridView.ApplyRange
        highlightMoveDuration: Theme.normal
        boundsBehavior: Flickable.StopAtBounds
        header: Item { height: 20 }
        footer: Item { height: 60 }
        delegate: Item {
            id: cell
            required property int index
            readonly property var entry: root.at(index)
            width: grid.cellWidth; height: grid.cellHeight
            z: GridView.isCurrentItem ? 1 : 0
            Component.onCompleted: root.need(Math.floor(index / root.size))
            MediaCard {
                x: 14 + grid.room
                width: grid.cellWidth - 28
                focus: true
                item: cell.entry
                shape: root.shape
                onActiveFocusChanged: if (activeFocus) grid.currentIndex = cell.index
                onActivated: if (item) root.app.show(item, root.item.id)
                onMenuRequested: root.app.menu(item, root.item.id)
            }
            GridView.onIsCurrentItemChanged: if (GridView.isCurrentItem && grid.activeFocus) children[0].forceActiveFocus()
        }
        onActiveFocusChanged: if (activeFocus && currentItem) currentItem.children[0].forceActiveFocus()
        onCurrentItemChanged: if (activeFocus && currentItem) currentItem.children[0].forceActiveFocus()
    }
    // Hides cards that scroll under the title.
    Spinner { anchors.centerIn: parent; visible: root.total < 0 }
    EmptyState {
        anchors.centerIn: parent
        visible: root.total === 0
        icon: root.error ? "warning-circle" : "folder"
        title: root.error ? "This can't be opened" : "Nothing in here"
        message: root.error || root.emptyText
    }
}
