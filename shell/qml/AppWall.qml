import QtQuick
import TV.UI

// Every installed app in a grid, for the "App wall" home layout. "Move" in the menu lets the arrows carry an app about.
FocusScope {
    id: root
    property AppFlow flow
    property bool present: count > 0
    readonly property int count: Tv.homeApps.length
    readonly property int columns: Math.max(1, Math.floor((width - 2 * Theme.marginX + gap) / (Theme.tile + gap)))
    readonly property int gap: 28
    readonly property real cellWidth: (width - 2 * Theme.marginX - (columns - 1) * gap) / columns
    readonly property real cellHeight: cellWidth * 9 / 16 + 30 + Theme.caption + gap
    property string focusedId: ""
    property int index: 0
    property string movingId: ""
    readonly property real focusY: Math.floor(index / columns) * cellHeight      // the page scrolls to this
    signal here(var item)
    visible: present
    height: present ? Math.ceil(count / columns) * cellHeight + Theme.gapLarge : 0

    function go(i) { if (i < 0 || i >= count) return false; cells.itemAt(i).forceActiveFocus(); return true }
    function down() { return go(index + columns) || (Math.floor(index / columns) < Math.floor((count - 1) / columns) && go(count - 1)) }
    Keys.onLeftPressed: event => event.accepted = index % columns > 0 && go(index - 1)
    Keys.onRightPressed: event => event.accepted = index % columns < columns - 1 && go(index + 1)
    Keys.onUpPressed: event => event.accepted = go(index - columns)
    Keys.onDownPressed: event => event.accepted = down()
    onActiveFocusChanged: if (!activeFocus && movingId && !flow.busy) movingId = ""
    // The same app stays selected when the list changes.
    onCountChanged: Qt.callLater(() => { if (index >= count) index = Math.max(0, count - 1) })

    function shift(step) {
        const ids = Tv.homeApps.map(a => a.id), from = ids.indexOf(movingId), to = from + step
        if (from < 0 || to < 0 || to >= ids.length) return
        ids.splice(from, 1)
        ids.splice(to, 0, movingId)
        Tv.saveOrder(ids.concat(Tv.hiddenApps))
        index = to
        Qt.callLater(go, to)
    }
    function moveKey(event) {
        const steps = {[Qt.Key_Left]: -1, [Qt.Key_Right]: 1, [Qt.Key_Up]: -columns, [Qt.Key_Down]: columns}
        if (steps[event.key]) shift(steps[event.key])
        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Back) movingId = ""
        return true
    }
    Connections {
        target: root.flow
        enabled: root.present
        function onMoveRequested(id) { root.movingId = id; root.forceActiveFocus() }
    }
    Repeater {
        id: cells
        model: Tv.homeApps
        AppTile {
            required property int index
            required property var modelData
            x: Theme.marginX + index % root.columns * (root.cellWidth + root.gap)
            y: Math.floor(index / root.columns) * root.cellHeight
            width: root.cellWidth
            app: modelData
            focus: index === root.index
            moving: root.movingId !== "" && root.movingId === modelData.id
            intercept: moving ? root.moveKey : null
            progress: Tv.progressOf(modelData.id)
            onActivated: Tv.open(modelData.id)
            onMenuRequested: root.flow.menu(modelData, true)
            onFocusedChanged: if (focused) { root.index = index; root.here(modelData) }
        }
    }
}
