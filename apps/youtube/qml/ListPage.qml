import QtQuick
import TV.System
import TV.UI

// All videos of a channel or playlist, loaded as you scroll.
FocusScope {
    id: root
    required property var app
    required property var item
    property var videos: []
    property string next
    property bool loading: true           // at first, so that "nothing here" does not flash up and take the focus
    property bool _asked: false
    property bool ended: false
    property string problem
    readonly property string playlistId: item.kind === "channel" ? Tube.uploads(item.id) : item.id

    function more() {
        if (_asked || ended) return
        _asked = loading = true
        problem = ""
        Tube.playlist(playlistId, next, (v, e, token) => {
            if (!root) return
            _asked = false
            if (e) { problem = e.reason === "playlistNotFound" ? "There are no videos here." : e.message; loading = false; return }
            const known = {}
            for (const x of videos) known[x.id] = true
            videos = videos.concat(v.filter(x => !known[x.id]))
            next = token
            ended = !token
            loading = false
        })
    }
    Component.onCompleted: more()

    Ground { anchors.fill: parent; tint: Theme.colorFor(root.item.title); dimming: 0.45 }
    Row {
        x: Theme.marginX; y: Theme.marginY
        spacing: 28
        opacity: grid.contentY > 20 ? 0 : 1
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        RoundedImage { visible: root.item.kind === "channel"; width: Look.tv ? 120 : 96; height: width; radius: width / 2; source: root.item.image || "" }
        TvText { anchors.verticalCenter: parent.verticalCenter; width: Math.min(implicitWidth, 1300); kind: "title"; font.family: Look.font; text: root.item.title }
    }
    GridView {
        id: grid
        anchors { fill: parent; topMargin: Look.tv ? 210 : 180; leftMargin: Theme.marginX - 14; rightMargin: Theme.marginX - 14 }
        focus: true
        visible: count > 0
        onVisibleChanged: if (visible && root.activeFocus) forceActiveFocus()
        cellWidth: Math.floor(width / 4)
        cellHeight: (cellWidth - 28) * 9 / 16 + Look.captions + 34
        model: KeyedModel { items: root.videos }
        cacheBuffer: 800
        preferredHighlightBegin: 20
        preferredHighlightEnd: height - 60
        highlightRangeMode: GridView.ApplyRange
        highlightMoveDuration: Theme.normal
        boundsBehavior: Flickable.StopAtBounds
        header: Item { height: 20 }
        footer: Item { height: 60 }
        onCurrentIndexChanged: if (currentIndex > count - 12) root.more()
        // A new item is not given the focus by itself.
        onActiveFocusChanged: if (activeFocus && currentItem) currentItem.forceActiveFocus()
        onCurrentItemChanged: if (activeFocus && currentItem) currentItem.forceActiveFocus()
        delegate: FocusScope {
            id: cell
            required property int index
            required property var modelData
            width: grid.cellWidth; height: grid.cellHeight
            z: GridView.isCurrentItem ? 1 : 0
            Loader {
                // Both looks are used in the same way.
                readonly property real gap: 28
                x: gap / 2
                width: parent.width - gap
                focus: true
                sourceComponent: Look.tv ? tile : card
                onActiveFocusChanged: if (activeFocus) grid.currentIndex = cell.index
                Component { id: tile; TubeTile { focus: true; item: cell.modelData; onActivated: root.app.open(item, root.videos); onMenuRequested: root.app.menu(item, root.videos) } }
                Component { id: card; TubeCard { focus: true; item: cell.modelData; onActivated: root.app.open(item, root.videos); onMenuRequested: root.app.menu(item, root.videos) } }
            }
        }
    }
    Spinner { anchors.centerIn: parent; visible: root.loading && !root.videos.length }
    EmptyState {
        anchors.centerIn: parent
        visible: !root.loading && !root.videos.length
        enabled: visible
        icon: root.problem ? "warning-circle" : "monitor-play"
        title: root.problem ? "This can't be shown" : "No videos here"
        message: root.problem
        action: root.problem ? "Try again" : ""
        onActivated: root.more()
        onVisibleChanged: if (visible && root.activeFocus) forceActiveFocus()
    }
}
