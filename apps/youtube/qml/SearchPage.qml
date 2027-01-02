import QtQuick
import TV.System
import TV.UI
import TV.YouTube

// The keyboard on the left, results on the right. YouTube allows this app 100 searches a day, so it searches only when
// asked to, not at every letter.
FocusScope {
    id: root
    required property var app
    property string text
    property string asked
    property bool loading: false
    property string problem
    property var videos: []
    property var channels: []
    property var recent: Store.read("searches").items || []
    readonly property var results: channels.slice(0, 3).concat(videos)

    function start(t) { text = t; submit() }
    function submit() {
        const q = text.trim()
        if (!q || loading) return
        asked = q; loading = true; problem = ""; videos = []; channels = []
        recent = [q].concat(recent.filter(r => r !== q)).slice(0, 6)
        Store.write("searches", {items: recent})
        Tube.search(q, (v, c, e) => {
            if (!root) return
            loading = false
            videos = v; channels = c
            if (e) problem = e.message
            else if (results.length) { grid.currentIndex = 0; grid.forceActiveFocus() }
        })
    }
    // A real keyboard types from anywhere here.
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Backspace) text = text.slice(0, -1)
        else if (event.text.length === 1 && event.text >= " ") text += event.text
        else { event.accepted = false; return }
        event.accepted = true
    }

    Ground { anchors.fill: parent; tint: "#7a2430"; dimming: 0.55 }
    Column {
        id: left
        x: Theme.marginX; y: Theme.marginY
        width: keys.width
        spacing: 24
        Rectangle {
            width: parent.width; height: 84; radius: Look.tv ? 42 : Theme.radius
            color: Look.tv ? Look.chip : Theme.surface
            Icon { x: 24; anchors.verticalCenter: parent.verticalCenter; name: "magnifying-glass"; size: 36; color: Theme.textMuted }
            TvText { x: 76; width: parent.width - 96; anchors.verticalCenter: parent.verticalCenter; font.family: Look.font; text: root.text || "Search YouTube"; dim: !root.text; elide: root.text ? Text.ElideLeft : Text.ElideRight }
        }
        Keyboard {
            id: keys
            mode: "search"
            focus: true
            keySize: 76
            onTyped: s => root.text += s
            onBackspace: root.text = root.text.slice(0, -1)
            onClear: root.text = ""
            Keys.onDownPressed: go.forceActiveFocus()
            Keys.onRightPressed: if (root.results.length) grid.forceActiveFocus()
        }
        TvButton {
            id: go
            width: parent.width
            icon: "magnifying-glass"; text: "Search"; primary: true; busy: root.loading
            onActivated: root.submit()
            Keys.onUpPressed: keys.forceActiveFocus()
            Keys.onDownPressed: if (past.count) past.itemAt(0).forceActiveFocus()
            Keys.onRightPressed: if (root.results.length) grid.forceActiveFocus()
        }
        Column {
            width: parent.width
            spacing: 4
            Repeater {
                id: past
                model: root.recent.slice(0, 2)
                SettingRow {
                    required property int index
                    required property string modelData
                    width: left.width; implicitHeight: 72
                    kind: "plain"; icon: "clock-counter-clockwise"; title: modelData
                    onActivated: root.start(modelData)
                    Keys.onUpPressed: index ? past.itemAt(index - 1).forceActiveFocus() : go.forceActiveFocus()
                    Keys.onDownPressed: if (index < past.count - 1) past.itemAt(index + 1).forceActiveFocus()
                    Keys.onRightPressed: if (root.results.length) grid.forceActiveFocus()
                }
            }
        }
    }
    GridView {
        id: grid
        readonly property int columns: Look.tv ? 2 : 3
        anchors { left: left.right; leftMargin: 50; right: parent.right; rightMargin: Theme.marginX - 14; top: parent.top; bottom: parent.bottom }
        cellWidth: Math.floor(width / columns)
        cellHeight: (cellWidth - 40) * 9 / 16 + Look.captions + 34
        clip: true
        model: KeyedModel { items: root.results }
        header: Item { height: Theme.marginY }
        footer: Item { height: 60 }
        preferredHighlightBegin: Theme.marginY
        preferredHighlightEnd: height - 60
        highlightRangeMode: GridView.ApplyRange
        highlightMoveDuration: Theme.normal
        boundsBehavior: Flickable.StopAtBounds
        Keys.onLeftPressed: event => { if (currentIndex % columns === 0) keys.forceActiveFocus(); else event.accepted = false }
        Keys.onRightPressed: event => event.accepted = Look.tv && currentIndex % columns === columns - 1      // stay in the row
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
                readonly property real gap: 40
                x: gap / 2
                width: parent.width - gap
                focus: true
                sourceComponent: Look.tv ? tile : card
                onActiveFocusChanged: if (activeFocus) grid.currentIndex = cell.index
                Component { id: tile; TubeTile { focus: true; item: cell.modelData; onActivated: root.app.open(item, root.videos); onMenuRequested: root.app.menu(item, root.videos) } }
                Component { id: card; TubeCard { focus: true; item: cell.modelData; shape: "wide"; subtitle: item.kind === "channel" ? "Channel" : Tube.caption(item); onActivated: root.app.open(item, root.videos); onMenuRequested: root.app.menu(item, root.videos) } }
            }
        }
    }
    TvText {
        anchors.centerIn: grid
        width: grid.width - 100
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        muted: true
        visible: !root.loading && !root.results.length
        text: root.problem || (root.asked ? "Nothing found for “" + root.asked + "”." : "Type what you are looking for, then press Search.")
    }
    Spinner { anchors.centerIn: grid; visible: root.loading }
}
