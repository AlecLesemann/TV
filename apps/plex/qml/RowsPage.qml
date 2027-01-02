import QtQuick
import TV.UI

// The start page of the server, or of one library.
FocusScope {
    id: root
    required property var app
    required property string rowsId
    property int inset: Theme.marginY
    property var rows: []
    property bool loading: true
    property string problem
    property var here: null
    property string picture
    readonly property bool offline: !!app.server && !app.server.available
    onOfflineChanged: if (!offline) load()
    signal up()
    function focusRows() { list.forceActiveFocus() }

    property int _asked: 0
    function load() {
        const n = ++_asked
        Library.service.json("Rows", [rowsId], (r, e) => {
            if (!root || n !== _asked) return
            loading = false
            problem = e ? e.message : ""
            if (!e) rows = r
        })
    }
    function retry() { loading = true; Library.service.call("Scan", [""]); load() }
    Component.onCompleted: load()
    Connections { target: Library; function onChanged() { root.load() } function onHistory() { root.load() } }

    // The picture behind follows the focus, once it rests.
    Timer {
        id: rest
        interval: 600
        onTriggered: {
            const i = root.here
            if (!i || ["movie", "show", "season", "episode"].indexOf(i.kind) < 0) { root.picture = ""; return }
            if (i.backdrop) { root.picture = i.backdrop; return }
            Library.service.json("Get", [i.id], (r, e) => { if (root && root.here === i) root.picture = e ? "" : r.backdrop || "" })
        }
    }
    Backdrop { anchors.fill: parent; tint: root.here ? Theme.colorFor(root.here.title) : "#8a6400"; image: root.picture; dimming: 0.5 }
    RowList {
        id: list
        anchors { fill: parent; topMargin: root.inset }
        app: root.app
        focus: true
        clip: root.inset > Theme.marginY
        visible: root.rows.length > 0 && !root.offline
        rows: root.rows
        onVisibleChanged: if (visible && root.activeFocus) forceActiveFocus()
        onUp: root.up()
        onLooked: item => { root.here = item; rest.restart() }
    }
    Spinner { anchors.centerIn: parent; visible: root.loading && !root.rows.length && !root.offline }
    EmptyState {
        anchors.centerIn: parent
        visible: root.offline || !root.loading && !root.rows.length
        enabled: visible
        icon: root.offline || root.problem ? "plugs" : "film-strip"
        title: root.offline ? "Your Plex server is not there" : root.problem ? "This can't be shown" : "Nothing here yet"
        message: root.offline ? "Check that the computer “" + root.app.server.name + "” is on and in the same network as this TV. This page comes back by itself." : root.problem || "Add films, series or music to your Plex server, and they appear here."
        action: "Try again"
        onActivated: root.retry()
        onVisibleChanged: if (visible && root.activeFocus) forceActiveFocus()
        Keys.onUpPressed: root.up()
    }
}
