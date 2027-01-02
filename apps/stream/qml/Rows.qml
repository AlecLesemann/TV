import QtQuick
import TV.System
import TV.UI

// Rows of posters: [{id, title, items}].
FocusScope {
    id: root
    required property var app
    property var rows: []
    property bool loading: false
    property string problem
    property string emptyTitle
    property string emptyAction: "Try again"
    property var here: null
    readonly property bool touched: list.currentIndex > 0 || (list.currentItem && list.currentItem.currentIndex > 0)
    signal retry()

    Backdrop { anchors.fill: parent; tint: root.here && root.here.kind !== "find" ? Theme.colorFor(root.here.title) : Titles.me.tint; dimming: 0.35 }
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
            width: root.width
            title: modelData.title
            items: modelData.items
            itemHeight: 330 + 20 + Theme.caption * 2.6
            delegate: TitleCard {
                required property int index
                required property var modelData
                item: modelData
                onActivated: root.app.open(modelData)
                onMenuRequested: root.app.menu(modelData)
                onFocusedChanged: if (focused) root.here = modelData
            }
        }
    }
    Spinner { anchors.centerIn: parent; visible: root.loading && !root.rows.length }
    EmptyState {
        anchors.centerIn: parent
        visible: !root.loading && !root.rows.length
        enabled: visible
        icon: root.problem ? "warning-circle" : "television"
        title: root.emptyTitle
        message: root.problem
        action: root.emptyAction
        onActivated: root.retry()
        onVisibleChanged: if (visible && root.activeFocus) forceActiveFocus()
    }
}
