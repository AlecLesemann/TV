import QtQuick
import TV.System
import TV.UI
import TV.Spotify

// Rows of cards. `rows` is [{id, title, items}].
FocusScope {
    id: root
    required property var app
    property var rows: []
    property bool loading: true
    property string problem                // shown when there is nothing else
    property string emptyText: "Play or save something in Spotify, and it appears here."
    property var here: null
    property int inset: Theme.marginY
    property color tint: "#1f5a3a"
    function focusRows() { list.forceActiveFocus() }
    signal retry()
    signal up()                            // from the first row
    readonly property bool empty: !loading && rows.length === 0

    Backdrop { anchors.fill: parent; tint: root.here ? Theme.colorFor(root.here.title) : root.tint; dimming: 0.35 }
    TvList {
        id: list
        anchors { fill: parent; topMargin: root.inset }
        focus: true
        clip: root.inset > Theme.marginY
        visible: root.rows.length > 0
        onVisibleChanged: if (visible && root.activeFocus) forceActiveFocus()
        model: KeyedModel { items: root.rows }
        spacing: 40
        cacheBuffer: 1200
        preferredHighlightBegin: 0
        preferredHighlightEnd: Math.min(560, height)
        highlightRangeMode: ListView.ApplyRange
        highlightMoveDuration: Theme.normal
        footer: Item { height: 80 }
        Keys.onUpPressed: event => { if (currentIndex <= 0) root.up(); else event.accepted = false }
        delegate: ContentRow {
            id: row
            required property int index
            required property var modelData
            width: root.width
            title: modelData.title
            items: modelData.items
            itemHeight: 240 + 20 + Theme.caption * 2.6
            delegate: SpotCard {
                required property int index
                required property var modelData
                implicitWidth: 240
                item: modelData
                onActivated: root.app.open(modelData, row.modelData.items)
                onMenuRequested: root.app.menu(modelData)
                onFocusedChanged: if (focused) root.here = modelData
            }
        }
    }
    Spinner { anchors.centerIn: parent; visible: root.loading && root.rows.length === 0 }
    EmptyState {
        anchors.centerIn: parent
        visible: root.empty
        enabled: visible
        icon: root.problem ? "warning-circle" : "music-notes"
        title: root.problem ? "Spotify can't be shown" : "Nothing here yet"
        message: root.problem || root.emptyText
        action: "Try again"
        onActivated: root.retry()
        onVisibleChanged: if (visible && root.activeFocus) forceActiveFocus()
    }
}
