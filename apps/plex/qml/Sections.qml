import QtQuick
import TV.UI

// The rail on the left and the section it chose: search, home, each library of the server, and the account.
FocusScope {
    id: root
    required property var app
    property string section: "home"
    property var libraries: []
    readonly property var all: [{id: "search", icon: "magnifying-glass", text: "Search"}, {id: "home", icon: "house", text: "Home"}]
        .concat(libraries.map(l => ({id: l.id, icon: kindIcon(l), text: l.title, library: l})), [{id: "account", icon: "user-circle", text: "Account"}])
    readonly property var chosen: all.find(s => s.id === section) || all[1]
    readonly property bool open: rail.activeFocus
    function kindIcon(l) { const m = /:s\.(\w+)\./.exec(l.id); return ({movie: "film-strip", show: "television", artist: "music-notes", photo: "image"})[m ? m[1] : ""] || "folder" }

    function load() {
        if (!app.serverId) return
        Library.service.json("Browse", ["src:" + app.serverId, 0, 50], (r, e) => {
            // The list stays as it was while the server is away.
            if (!root || e) return
            if (JSON.stringify(r.items.map(i => [i.id, i.title])) !== JSON.stringify(libraries.map(i => [i.id, i.title]))) libraries = r.items
        })
    }
    Component.onCompleted: load()
    Connections { target: root.app; function onServerIdChanged() { root.libraries = []; root.section = "home"; root.load() } }
    Connections { target: Library; function onChanged() { root.load() } function onSourcesChanged() { if (!root.libraries.length) root.load() } }

    Loader {
        id: page
        x: 64
        width: parent.width - x
        height: parent.height
        focus: true
        // A new page for each library.
        property string key: root.app.serverId + "/" + root.chosen.id
        onKeyChanged: { sourceComponent = null; choose() }
        Component.onCompleted: choose()
        function choose() { sourceComponent = root.chosen.library ? library : ({search: search, account: account})[root.chosen.id] || home }
        onLoaded: item.focus = true
        opacity: root.open ? 0.5 : 1
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
    }
    Component { id: search; SearchPage { app: root.app } }
    Component { id: home; RowsPage { app: root.app; rowsId: "src:" + root.app.serverId } }
    Component { id: library; LibraryPage { app: root.app; library: root.chosen.library } }
    Component { id: account; AccountPage { app: root.app } }

    Keys.onLeftPressed: if (!root.open) rail.forceActiveFocus()
    Keys.onRightPressed: if (root.open) page.forceActiveFocus()
    Keys.onBackPressed: event => {
        if (!root.open) rail.forceActiveFocus()
        else if (section !== "home") { section = "home"; buttons.itemAt(1).forceActiveFocus() }
        else event.accepted = false
    }

    Rectangle {
        anchors { top: parent.top; bottom: parent.bottom; left: parent.left }
        width: root.open ? 440 : 128
        color: Theme.alpha(Theme.bg, root.open ? 1 : 0.6)
        TvText { x: 46; y: Theme.marginY; visible: root.open; kind: "heading"; text: "Plex" }
        FocusScope {
            id: rail
            anchors.fill: parent
            onActiveFocusChanged: if (activeFocus) buttons.itemAt(Math.max(0, root.all.indexOf(root.chosen))).forceActiveFocus()
            Flickable {
                id: shelf
                anchors { fill: parent; topMargin: 130; bottomMargin: 40 }
                clip: true
                interactive: false
                contentHeight: column.height
                function reveal(b) { contentY = Math.max(0, Math.min(Math.max(0, contentHeight - height), b.y - height / 2 + b.height / 2)) }
                Behavior on contentY { NumberAnimation { duration: Theme.fast } }
                Column {
                    id: column
                    x: 28
                    topPadding: Math.max(0, (shelf.height - buttons.count * 88) / 2 - 50)
                    spacing: 16
                    Repeater {
                        id: buttons
                        model: root.all.length
                        Focusable {
                            id: button
                            required property int index
                            readonly property var entry: root.all[index] || ({})
                            readonly property bool chosen: root.chosen.id === entry.id
                            readonly property color ink: focused ? Theme.focusText : chosen ? Theme.text : Theme.textMuted
                            width: root.open ? 384 : 72
                            height: 72
                            Accessible.name: entry.text || ""
                            onActiveFocusChanged: if (activeFocus) shelf.reveal(this)
                            Keys.onUpPressed: if (index > 0) buttons.itemAt(index - 1).forceActiveFocus()
                            Keys.onDownPressed: if (index < buttons.count - 1) buttons.itemAt(index + 1).forceActiveFocus()
                            onActivated: { root.section = entry.id; page.forceActiveFocus() }
                            Rectangle { anchors.fill: parent; radius: Theme.pill(height); border.width: button.focused ? Theme.focusBorder : 0; border.color: Theme.ringColor; color: button.focused ? Theme.focusFill : button.chosen ? Theme.surfaceStrong : "transparent" }
                            Icon { x: 18; anchors.verticalCenter: parent.verticalCenter; name: button.entry.icon || "folder"; size: 36; filled: button.chosen; color: button.ink }
                            TvText { visible: root.open; x: 80; width: parent.width - 104; anchors.verticalCenter: parent.verticalCenter; text: button.entry.text || ""; color: button.ink }
                        }
                    }
                }
            }
        }
    }
}
