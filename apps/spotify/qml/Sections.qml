import QtQuick
import TV.UI

// The rail on the left and the section it chose.
FocusScope {
    id: root
    required property var app
    property string section: "home"
    property string query
    readonly property var all: [{id: "search", icon: "magnifying-glass", text: "Search"}, {id: "home", icon: "house", text: "Home"}, {id: "library", icon: "books", text: "Your Library"},
                                {id: "now", icon: "waveform", text: "Now playing"}, {id: "account", icon: "user-circle", text: "Account"}]
    readonly property bool open: rail.activeFocus

    function show(name, text) { query = text || ""; if (section === name) { if (text && page.item.start) page.item.start(text) } else section = name; page.forceActiveFocus() }

    Loader {
        id: page
        x: 64
        width: parent.width - x
        height: parent.height
        focus: true
        sourceComponent: ({search: search, home: home, library: library, account: account})[root.section]
        onLoaded: { item.focus = true; if (root.query && item.start) item.start(root.query); root.query = "" }
        opacity: root.open ? 0.5 : 1
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
    }
    Component { id: search; SearchPage { app: root.app } }
    Component { id: home; HomePage { app: root.app } }
    Component { id: library; LibraryPage { app: root.app } }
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
        width: root.open ? 400 : 128
        color: Theme.alpha(Theme.bg, root.open ? 1 : 0.6)
        // Spotify wants to be named wherever its catalogue is shown.
        Row {
            x: 40; y: Theme.marginY
            spacing: 16
            Icon { name: "spotify-logo"; size: 48; filled: true; color: Theme.text; anchors.verticalCenter: parent.verticalCenter }
            TvText { visible: root.open; kind: "heading"; text: "Spotify"; anchors.verticalCenter: parent.verticalCenter }
        }
        FocusScope {
            id: rail
            anchors.fill: parent
            onActiveFocusChanged: if (activeFocus) buttons.itemAt(root.all.findIndex(s => s.id === root.section)).forceActiveFocus()
            Column {
                anchors.verticalCenter: parent.verticalCenter
                x: 28
                spacing: 16
                Repeater {
                    id: buttons
                    model: root.all
                    Focusable {
                        id: button
                        required property int index
                        required property var modelData
                        readonly property bool chosen: root.section === modelData.id
                        readonly property color ink: focused ? Theme.focusText : chosen ? Theme.text : Theme.textMuted
                        width: root.open ? 344 : 72
                        height: 72
                        Accessible.name: modelData.text
                        Keys.onUpPressed: if (index > 0) buttons.itemAt(index - 1).forceActiveFocus()
                        Keys.onDownPressed: if (index < buttons.count - 1) buttons.itemAt(index + 1).forceActiveFocus()
                        onActivated: { if (modelData.id === "now") { page.forceActiveFocus(); root.app.showNow() } else { root.section = modelData.id; page.forceActiveFocus() } }
                        Rectangle { anchors.fill: parent; radius: Theme.pill(height); border.width: button.focused ? Theme.focusBorder : 0; border.color: Theme.ringColor; color: button.focused ? Theme.focusFill : button.chosen ? Theme.surfaceStrong : "transparent" }
                        Icon { x: 18; anchors.verticalCenter: parent.verticalCenter; name: button.modelData.icon; size: 36; filled: button.chosen; color: button.ink }
                        TvText { visible: root.open; x: 80; anchors.verticalCenter: parent.verticalCenter; text: button.modelData.text; color: button.ink }
                    }
                }
            }
        }
    }
}
