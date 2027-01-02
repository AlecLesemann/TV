import QtQuick
import TV.System
import TV.UI

// Rows of cards. Subclasses set `rows` to [{id, title, items}] and say when they are done loading.
FocusScope {
    id: root
    required property var app
    property var rows: []
    property bool loading: true
    property string problem                // shown when there is nothing else
    property string emptyTitle: "Nothing here yet"
    property string emptyText
    property var here: null
    signal retry()
    readonly property bool empty: !loading && rows.length === 0

    Backdrop { anchors.fill: parent; tint: root.here ? Theme.colorFor(root.here.channel || root.here.title) : "#7a2430"; dimming: 0.35 }
    TvList {
        id: list
        anchors { fill: parent; topMargin: Theme.marginY }
        focus: true
        visible: root.rows.length > 0
        onVisibleChanged: if (visible && root.activeFocus) forceActiveFocus()
        model: KeyedModel { items: root.rows }
        spacing: 40
        cacheBuffer: 1200
        preferredHighlightBegin: 0
        preferredHighlightEnd: 560
        highlightRangeMode: ListView.ApplyRange
        highlightMoveDuration: Theme.normal
        footer: Item { height: 80 }
        delegate: ContentRow {
            id: row
            required property int index
            required property var modelData
            readonly property bool square: modelData.items.length > 0 && modelData.items[0].kind === "channel"
            width: root.width
            title: modelData.title
            items: modelData.items
            itemHeight: (square ? 200 : 216) + 20 + Theme.caption * 2.6
            delegate: TubeCard {
                required property int index
                required property var modelData
                implicitWidth: row.square ? 200 : 384
                item: modelData
                shape: row.square ? "square" : "wide"
                onActivated: root.app.open(modelData, row.modelData.items)
                onMenuRequested: root.app.menu(modelData, row.modelData.items)
                onFocusedChanged: if (focused) root.here = modelData
            }
        }
    }
    Spinner { anchors.centerIn: parent; visible: root.loading && root.rows.length === 0 }
    EmptyState {
        anchors.centerIn: parent
        visible: root.empty
        enabled: visible
        icon: root.problem ? "warning-circle" : "monitor-play"
        title: root.problem ? "YouTube can't be shown" : root.emptyTitle
        message: root.problem || root.emptyText
        action: "Try again"
        onActivated: root.retry()
        onVisibleChanged: if (visible && root.activeFocus) forceActiveFocus()
    }
}
