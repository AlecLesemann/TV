import QtQuick
import TV.UI

// Row of apps. With `reorderable`, "Move" in the menu lets Left and Right carry an app along the row.
ContentRow {
    id: root
    property AppFlow flow
    property bool reorderable: false
    property string movingId: ""
    signal here(var item)
    property bool present: count > 0      // not `visible`, which is also false while the page is hidden
    visible: present
    width: parent ? parent.width : 0
    height: present ? implicitHeight + Theme.gapLarge : 0
    itemHeight: 268 * 9 / 16 + 30 + Theme.caption
    onActiveFocusChanged: {
        if (activeFocus && currentItem) here(currentItem.modelData)
        if (!activeFocus && movingId && !flow.busy) movingId = ""
    }
    function shift(step) {
        const ids = Tv.installed.map(a => a.id)
        const from = ids.indexOf(movingId), to = from + step
        if (from < 0 || to < 0 || to >= ids.length) return
        ids.splice(from, 1)
        ids.splice(to, 0, movingId)
        Tv.saveOrder(ids)
        currentIndex = to
    }
    Connections {
        target: root.flow
        enabled: root.reorderable
        function onMoveRequested(id) { root.movingId = id; root.forceActiveFocus() }
    }
    // While an app is being moved, its tile sends every key here.
    function moveKey(event) {
        if (event.key === Qt.Key_Left) shift(-1)
        else if (event.key === Qt.Key_Right) shift(1)
        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Back) movingId = ""
        return true
    }
    delegate: AppTile {
        required property int index
        required property var modelData
        app: modelData
        moving: root.movingId !== "" && root.movingId === modelData.id
        intercept: moving ? root.moveKey : null
        progress: Tv.progress[modelData.id] === undefined ? -1 : Tv.progress[modelData.id]
        onActivated: modelData.installed ? Tv.open(modelData.id) : root.flow.showDetails(modelData)
        onMenuRequested: root.flow.menu(modelData, root.reorderable)
        onFocusedChanged: if (focused) root.here(modelData)
    }
}
