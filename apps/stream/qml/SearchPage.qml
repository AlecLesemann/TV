import QtQuick
import TV.System
import TV.UI

// The keyboard on the left, results on the right, looked up a moment after the last letter.
FocusScope {
    id: root
    required property var app
    property string text
    property string asked
    property bool loading: false
    property string problem
    property var results: []
    property bool jump: false              // go to the results once they are there

    function start(t) { text = t; submit() }
    function submit() { jump = true; if (asked === text.trim() && !loading) show(); else look() }
    function show() { if (jump && results.length) { jump = false; grid.currentIndex = 0; grid.forceActiveFocus() } }
    function look() {
        pause.stop()
        const q = text.trim()
        asked = q
        if (!q) { results = []; loading = false; return }
        loading = true
        Titles.find(q, (found, p) => { if (!root || asked !== q) return; loading = false; results = found; problem = p; show() })
    }
    onTextChanged: { jump = false; pause.restart() }
    Timer { id: pause; interval: 700; onTriggered: if (root.text.trim() !== root.asked) root.look() }
    // A real keyboard types from anywhere here.
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Backspace) text = text.slice(0, -1)
        else if (event.text.length === 1 && event.text >= " ") text += event.text
        else { event.accepted = false; return }
        event.accepted = true
    }

    Backdrop { anchors.fill: parent; tint: Titles.me.tint; dimming: 0.55 }
    Column {
        id: left
        x: Theme.marginX; y: Theme.marginY
        width: keys.width
        spacing: 24
        Rectangle {
            width: parent.width; height: 84; radius: Theme.radius
            color: Theme.surface
            Icon { x: 24; anchors.verticalCenter: parent.verticalCenter; name: "magnifying-glass"; size: 36; color: Theme.textMuted }
            TvText { x: 76; width: parent.width - 96; anchors.verticalCenter: parent.verticalCenter; text: root.text || "Search " + Titles.me.name; dim: !root.text; elide: root.text ? Text.ElideLeft : Text.ElideRight }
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
            Keys.onRightPressed: if (root.results.length) grid.forceActiveFocus()
        }
    }
    GridView {
        id: grid
        anchors { left: left.right; leftMargin: 50; right: parent.right; rightMargin: Theme.marginX - 14; top: parent.top; bottom: parent.bottom }
        readonly property int columns: 4
        cellWidth: Math.floor(width / columns)
        cellHeight: (cellWidth - 40) * 1.5 + 20 + Theme.caption * 2.6 + 34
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
        // A new item is not given the focus by itself.
        onActiveFocusChanged: if (activeFocus && currentItem) currentItem.forceActiveFocus()
        onCurrentItemChanged: if (activeFocus && currentItem) currentItem.forceActiveFocus()
        delegate: FocusScope {
            id: cell
            required property int index
            required property var modelData
            width: grid.cellWidth; height: grid.cellHeight
            z: GridView.isCurrentItem ? 1 : 0
            TitleCard {
                x: 20
                width: parent.width - 40
                focus: true
                item: cell.modelData
                onActiveFocusChanged: if (activeFocus) grid.currentIndex = cell.index
                onActivated: root.app.open(item)
                onMenuRequested: root.app.menu(item)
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
        text: root.problem || (root.asked ? "No series called “" + root.asked + "” found on " + Titles.me.name + "." : "Type the name of a series" + (Titles.key ? " or film." : "."))
    }
    Spinner { anchors.centerIn: grid; visible: root.loading && !root.results.length }
}
