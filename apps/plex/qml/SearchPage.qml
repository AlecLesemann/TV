import QtQuick
import TV.System
import TV.UI

// The keyboard on the left, rows of results on the right.
FocusScope {
    id: root
    required property var app
    property string text
    property string asked
    property bool loading: false
    property string problem
    property var rows: []
    readonly property var groups: [["movie", "Films"], ["show", "Series"], ["episode", "Episodes"], ["album", "Albums"], ["track", "Songs"]]
    readonly property int edge: left.x + left.width + 24

    // Typing searches by itself after a pause; the button also goes to the results.
    onTextChanged: if (text.trim().length > 1) pause.restart(); else pause.stop()
    Timer { id: pause; interval: 900; onTriggered: root.submit(false) }
    property bool _go: false
    function submit(go) {
        pause.stop()
        const q = text.trim()
        if (!q) return
        if (q === asked && !problem) { if (go && rows.length) results.forceActiveFocus(); else _go = go; return }
        asked = q; loading = true; problem = ""; _go = go
        Library.service.json("SearchSource", [app.serverId, q, 60], (v, e) => {
            if (!root || q !== asked) return
            loading = false
            rows = e ? [] : groups.map(g => ({id: g[0], title: g[1], items: v.filter(i => i.kind === g[0])})).filter(g => g.items.length)
            if (e) problem = e.message
            else if (rows.length) { results.currentIndex = 0; if (_go) results.forceActiveFocus() }
            _go = false
        })
    }
    Keys.onPressed: event => {             // a real keyboard types from anywhere here
        if (event.key === Qt.Key_Backspace) text = text.slice(0, -1)
        else if (event.text.length === 1 && event.text >= " ") text += event.text
        else { event.accepted = false; return }
        event.accepted = true
    }

    Backdrop { anchors.fill: parent; tint: "#8a6400"; dimming: 0.55 }
    Item {
        anchors { fill: parent; leftMargin: root.edge }
        clip: true
        RowList {
            id: results
            anchors { fill: parent; leftMargin: -40; topMargin: Theme.marginY }
            app: root.app
            rows: root.rows
            Keys.onLeftPressed: keys.forceActiveFocus()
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
            TvText { x: 76; width: parent.width - 96; anchors.verticalCenter: parent.verticalCenter; text: root.text || "Search your server"; dim: !root.text; elide: root.text ? Text.ElideLeft : Text.ElideRight }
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
            Keys.onRightPressed: if (root.rows.length) results.forceActiveFocus()
        }
    }
    TvText {
        anchors { left: parent.left; leftMargin: root.edge; right: parent.right; rightMargin: Theme.marginX; verticalCenter: parent.verticalCenter }
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        muted: true
        visible: !root.loading && !root.rows.length
        text: root.problem || (root.asked ? "Nothing found for “" + root.asked + "”." : "Type a film, series, episode or song.")
    }
    Spinner { anchors { verticalCenter: parent.verticalCenter; horizontalCenter: parent.horizontalCenter; horizontalCenterOffset: root.edge / 2 } visible: root.loading && !root.rows.length }
}
