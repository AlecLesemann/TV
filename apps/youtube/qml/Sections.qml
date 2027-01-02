import QtQuick
import TV.UI

// The rail on the left and the section it chose.
FocusScope {
    id: root
    required property var app
    property string section: "home"
    property string query
    // As in YouTube's own app: the account first, and "You" for what is yours.
    readonly property var all: Look.tv ? [{id: "account", icon: "user-circle", text: Tube.account.name || "Account"}, {id: "search", icon: "magnifying-glass", text: "Search"}, {id: "home", icon: "house", text: "Home"},
                                          {id: "subscriptions", icon: "monitor-play", text: "Subscriptions"}, {id: "library", icon: "folder-user", text: "You"}]
                               : [{id: "search", icon: "magnifying-glass", text: "Search"}, {id: "home", icon: "house", text: "Home"}, {id: "subscriptions", icon: "queue", text: "Subscriptions"},
                                {id: "library", icon: "books", text: "Library"}, {id: "account", icon: "user-circle", text: "Account"}]
    readonly property bool open: rail.activeFocus

    function show(name, text) { query = text || ""; if (section === name) { if (text && page.item.start) page.item.start(text) } else section = name; page.forceActiveFocus() }

    Loader {
        id: page
        x: Look.tv ? Look.rail - 64 : 64
        width: parent.width - x
        height: parent.height
        focus: true
        sourceComponent: ({search: search, home: home, subscriptions: subscriptions, library: library, account: account})[root.section]
        onLoaded: { item.focus = true; if (root.query && item.start) item.start(root.query); root.query = "" }
        opacity: root.open ? 0.5 : 1
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
    }
    Component { id: search; SearchPage { app: root.app } }
    Component { id: home; HomePage { app: root.app } }
    Component { id: subscriptions; SubscriptionsPage { app: root.app } }
    Component { id: library; LibraryPage { app: root.app } }
    Component { id: account; AccountPage { app: root.app } }

    Keys.onLeftPressed: if (!root.open) rail.forceActiveFocus()
    Keys.onRightPressed: if (root.open) page.forceActiveFocus()
    Keys.onBackPressed: event => {
        if (!root.open) rail.forceActiveFocus()
        else if (section !== "home") { section = "home"; buttons.itemAt(all.findIndex(s => s.id === "home")).forceActiveFocus() }
        else event.accepted = false
    }

    Rectangle {
        anchors { top: parent.top; bottom: parent.bottom; left: parent.left }
        width: root.open ? 400 : Look.rail
        color: Look.tv ? Look.bg : Theme.alpha(Theme.bg, root.open ? 1 : 0.6)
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
                        readonly property color ink: focused ? Theme.focusText : chosen || Look.tv ? Theme.text : Theme.textMuted
                        readonly property bool me: Look.tv && modelData.id === "account" && !!Tube.account.image
                        width: root.open ? 344 : 72
                        height: 72
                        Accessible.name: modelData.text
                        Keys.onUpPressed: if (index > 0) buttons.itemAt(index - 1).forceActiveFocus()
                        Keys.onDownPressed: if (index < buttons.count - 1) buttons.itemAt(index + 1).forceActiveFocus()
                        onActivated: { root.section = modelData.id; page.forceActiveFocus() }
                        Rectangle { anchors.fill: parent; radius: Theme.pill(height); border.width: button.focused ? Theme.focusBorder : 0; border.color: Theme.ringColor; color: button.focused ? Theme.focusFill : button.chosen ? (Look.tv ? Look.chip : Theme.surfaceStrong) : "transparent" }
                        RoundedImage { visible: button.me; x: 12; anchors.verticalCenter: parent.verticalCenter; width: 48; height: 48; radius: 24; source: button.me ? Tube.account.image : "" }
                        Icon { visible: !button.me; x: 18; anchors.verticalCenter: parent.verticalCenter; name: button.modelData.icon; size: 36; filled: button.chosen; color: button.ink }
                        TvText { visible: root.open; x: 80; anchors.verticalCenter: parent.verticalCenter; font.family: Look.font; text: button.modelData.text; color: button.ink }
                    }
                }
            }
        }
    }
}
