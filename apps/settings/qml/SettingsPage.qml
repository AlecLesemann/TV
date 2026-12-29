import QtQuick
import TV.UI

// A titled, scrolling column of lines. Up and Down walk through whatever is visible and enabled.
FocusScope {
    id: root
    property string title
    property string subtitle
    property bool busy: false
    default property alias lines: column.data
    property Item last: null
    property int lastIndex: 0

    function stops() {
        const all = []
        for (const c of column.children)
            if (c.visible && c.enabled && c.activeFocusOnTab) all.push(c)
        return all
    }
    function focusLine(item) {
        if (!item) return
        item.forceActiveFocus()
        reveal(item)
    }
    function reveal(item) {
        const list = stops()
        last = item
        lastIndex = Math.max(0, list.indexOf(item))
        // Headings and notes around the first and last line come into view with it.
        const top = lastIndex === 0 ? 0 : item.y - 120
        const bottom = lastIndex === list.length - 1 ? column.height : item.y + item.height + 120
        let y = flick.contentY
        if (bottom > y + flick.height) y = bottom - flick.height
        if (top < y) y = top
        scroll.to = Math.max(0, Math.min(y, Math.max(0, column.height - flick.height)))
        scroll.restart()
    }
    function step(direction) {
        const list = stops(), i = list.findIndex(x => x.activeFocus)
        const next = i < 0 ? Math.min(lastIndex, list.length - 1) : i + direction
        if (next < 0 || next >= list.length) return false
        focusLine(list[next])
        return true
    }
    // Lines can vanish while focused, for example when a device disconnects.
    function repair() {
        if (!activeFocus) return
        const list = stops()
        if (list.length && !list.some(x => x.activeFocus)) focusLine(list[Math.min(lastIndex, list.length - 1)])
    }
    onActiveFocusChanged: if (activeFocus) Qt.callLater(repair)
    onVisibleChanged: if (visible) Qt.callLater(repair)     // a page that slides in has focus before it is visible
    Keys.onUpPressed: event => { event.accepted = step(-1) }
    Keys.onDownPressed: event => { event.accepted = true; step(1) }

    Column {
        id: head
        width: parent.width
        spacing: 4
        Row {
            x: 28
            spacing: 24
            TvText { text: root.title; kind: "title" }
            Spinner { visible: root.busy; size: 40; anchors.verticalCenter: parent.verticalCenter; color: Theme.textMuted }
        }
        TvText { x: 28; width: parent.width - 56; visible: text !== ""; text: root.subtitle; muted: true; wrapMode: Text.WordWrap }
    }
    Flickable {
        id: flick
        anchors { fill: parent; topMargin: head.height + 24 }
        contentHeight: column.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        NumberAnimation { id: scroll; target: flick; property: "contentY"; duration: Theme.normal; easing.type: Theme.easing }
        Column {
            id: column
            width: flick.width
            spacing: 6
            onChildrenChanged: Qt.callLater(root.repair)
        }
    }
    // Follows focus given by the mouse, and lines that become hidden or disabled.
    Connections {
        target: root.Window.window
        function onActiveFocusItemChanged() {
            if (!root.activeFocus) return
            const line = root.stops().find(x => x.activeFocus)
            if (line) { if (line !== root.last) root.reveal(line) }
            else Qt.callLater(root.repair)
        }
    }
    Rectangle {
        // Says that there is more below.
        visible: flick.contentHeight - flick.contentY - flick.height > 40
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 70
        gradient: Gradient {
            GradientStop { position: 0; color: Theme.alpha(Theme.bg, 0) }
            GradientStop { position: 1; color: Theme.bg }
        }
    }
}
