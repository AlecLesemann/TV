import QtQuick
import TV.System
import TV.UI
import TV.Spotify

// The keyboard on the left, rows of results on the right.
FocusScope {
    id: root
    required property var app
    property string text
    property string asked
    property bool loading: false
    property string problem
    property var rows: []
    property var recent: Store.read("searches").items || []
    readonly property int edge: left.x + left.width + 24

    function start(t) { text = t; submit(true) }
    // Typing searches by itself after a pause; the button also goes to the results.
    onTextChanged: if (text.trim().length > 1) pause.restart(); else pause.stop()
    Timer { id: pause; interval: 900; onTriggered: root.submit(false) }
    property bool _go: false
    function submit(go) {
        pause.stop()
        const q = text.trim()
        if (!q) return
        if (go) { recent = [q].concat(recent.filter(r => r !== q)).slice(0, 6); Store.write("searches", {items: recent}) }
        if (q === asked && !problem) { if (go && rows.length) results.forceActiveFocus(); else _go = go; return }
        asked = q; loading = true; problem = ""; _go = go
        Spot.search(q, (v, e) => {
            if (!root || q !== asked) return
            loading = false
            rows = v
            if (e) problem = e.message
            else if (v.length) { results.currentIndex = 0; if (_go) results.forceActiveFocus() }
            _go = false
        })
    }
    Keys.onPressed: event => {             // a real keyboard types from anywhere here
        if (event.key === Qt.Key_Backspace) text = text.slice(0, -1)
        else if (event.text.length === 1 && event.text >= " ") text += event.text
        else { event.accepted = false; return }
        event.accepted = true
    }

    Backdrop { anchors.fill: parent; tint: "#1f5a3a"; dimming: 0.55 }
    Item {
        anchors { fill: parent; leftMargin: root.edge }
        clip: true
        TvList {
            id: results
            anchors { fill: parent; leftMargin: -40; topMargin: Theme.marginY }
            model: KeyedModel { items: root.rows }
            spacing: 36
            cacheBuffer: 1200
            preferredHighlightBegin: 0
            preferredHighlightEnd: 560
            highlightRangeMode: ListView.ApplyRange
            highlightMoveDuration: Theme.normal
            footer: Item { height: 80 }
            Keys.onLeftPressed: keys.forceActiveFocus()
            delegate: ContentRow {
                id: row
                required property int index
                required property var modelData
                width: results.width
                title: modelData.title
                items: modelData.items
                itemHeight: 240 + 20 + Theme.caption * 2.6
                delegate: SpotCard {
                    required property int index
                    required property var modelData
                    implicitWidth: 240
                    item: modelData
                    onActivated: root.app.open(modelData)
                    onMenuRequested: root.app.menu(modelData)
                }
            }
        }
    }
    Column {
        id: left
        x: Theme.marginX; y: Theme.marginY
        width: keys.width
        spacing: 24
        Rectangle {
            width: parent.width; height: 84; radius: Theme.radius
            color: Theme.surface
            Icon { x: 24; anchors.verticalCenter: parent.verticalCenter; name: "magnifying-glass"; size: 36; color: Theme.textMuted }
            TvText { x: 76; width: parent.width - 96; anchors.verticalCenter: parent.verticalCenter; text: root.text || "Search Spotify"; dim: !root.text; elide: root.text ? Text.ElideLeft : Text.ElideRight }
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
            Keys.onRightPressed: if (root.rows.length) results.forceActiveFocus()
        }
        TvButton {
            id: go
            width: parent.width
            icon: "magnifying-glass"; text: "Search"; primary: true; busy: root.loading
            onActivated: root.submit(true)
            Keys.onUpPressed: keys.forceActiveFocus()
            Keys.onDownPressed: if (past.count) past.itemAt(0).forceActiveFocus()
            Keys.onRightPressed: if (root.rows.length) results.forceActiveFocus()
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
                    Keys.onRightPressed: if (root.rows.length) results.forceActiveFocus()
                }
            }
        }
    }
    TvText {
        anchors { left: parent.left; leftMargin: root.edge; right: parent.right; rightMargin: Theme.marginX; verticalCenter: parent.verticalCenter }
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        muted: true
        visible: !root.loading && !root.rows.length
        text: root.problem || (root.asked ? "Nothing found for “" + root.asked + "”." : "Type a song, artist, album or podcast.")
    }
    Spinner { anchors { verticalCenter: parent.verticalCenter; horizontalCenter: parent.horizontalCenter; horizontalCenterOffset: root.edge / 2 } visible: root.loading && !root.rows.length }
}
