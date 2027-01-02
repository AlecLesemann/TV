import QtQuick
import TV.System

// A titled horizontal row. The focused card stays near the left edge while the row moves under it, and the row
// remembers its position. Delegates get the usual `index` and `modelData`, and must be Focusable.
FocusScope {
    id: root
    property string title
    property var items: []                 // objects with an `id`
    property alias delegate: list.delegate
    property alias currentIndex: list.currentIndex
    property alias currentItem: list.currentItem
    property alias count: list.count
    property alias spacing: list.spacing
    property alias list: list
    property alias titleItem: header
    property real itemHeight: 270
    implicitHeight: header.height + 22 + itemHeight

    TvText {
        id: header
        x: Theme.marginX
        text: root.title
        kind: "heading"
        color: root.activeFocus ? Theme.text : Theme.textMuted
        height: implicitHeight
    }
    TvList {
        id: list
        y: header.height + 22
        width: parent.width
        height: root.itemHeight
        model: KeyedModel { items: root.items }
        focus: true
        orientation: ListView.Horizontal
        spacing: 28
        leftMargin: 0
        header: Item { width: Theme.marginX }
        footer: Item { width: Theme.marginX }
        preferredHighlightBegin: Theme.marginX
        preferredHighlightEnd: width - Theme.marginX
        highlightRangeMode: ListView.ApplyRange
        highlightMoveDuration: Theme.normal
        cacheBuffer: 600
        reuseItems: true
        // Mouse focus goes to an item directly; make it the current one.
        Connections {
            target: root.Window.window
            function onActiveFocusItemChanged() {
                let item = root.Window.window.activeFocusItem
                while (item && item.parent !== list.contentItem)
                    item = item.parent
                if (item && item.index !== undefined && item.index !== list.currentIndex)
                    list.currentIndex = item.index
            }
        }
    }
}
