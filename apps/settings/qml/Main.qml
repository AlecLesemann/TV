import QtQuick
import TV.UI
import TV.System

TvWindow {
    id: root
    title: "Settings"
    readonly property var categories: [
        {id: "network", name: "Network", icon: "wifi-high"},
        {id: "bluetooth", name: "Bluetooth", icon: "bluetooth"},
        {id: "display", name: "Picture", icon: "monitor"},
        {id: "look", name: "Design and background", icon: "palette"},
        {id: "sound", name: "Sound", icon: "speaker-high"},
        {id: "remote", name: "Remote and keys", icon: "game-controller"},
        {id: "phone", name: "Phone remote", icon: "device-mobile"},
        {id: "apps", name: "Apps", icon: "squares-four"},
        {id: "storage", name: "Storage", icon: "hard-drives"},
        {id: "profiles", name: "Profiles", icon: "users"},
        {id: "parental", name: "Parental controls", icon: "lock-key"},
        {id: "accessibility", name: "Accessibility", icon: "person-arms-spread"},
        {id: "subtitles", name: "Subtitles and audio", icon: "subtitles"},
        {id: "power", name: "Power and screensaver", icon: "moon"},
        {id: "time", name: "Name and time", icon: "clock"},
        {id: "update", name: "System update", icon: "arrows-clockwise"},
        {id: "about", name: "About", icon: "info"},
    ]
    readonly property var files: ({
        network: "NetworkPage", bluetooth: "BluetoothPage", display: "DisplayPage", look: "LookPage", sound: "SoundPage", remote: "RemotePage", phone: "PhonePage", apps: "AppsPage",
        storage: "StoragePage", profiles: "ProfilesPage", parental: "ParentalPage", accessibility: "AccessibilityPage", subtitles: "SubtitlesPage",
        power: "PowerPage", time: "TimePage", update: "UpdatePage", about: "AboutPage"})
    property string shownPage: ""
    property bool unlocked: false
    property bool gateChecked: false

    Component.onCompleted: {
        App.host = dialogs
        const at = Application.arguments.indexOf("--options")
        let page = ""
        if (at > 0) try { page = JSON.parse(Application.arguments[at + 1]).page || "" } catch (e) {}
        open(page)
        gate()
    }
    function open(page) {
        const i = categories.findIndex(c => c.id === page)
        menu.currentIndex = Math.max(0, i)
        show(menu.currentIndex)
        menu.forceActiveFocus()
        if (i >= 0) detail.forceActiveFocus()
    }
    function show(i) {
        const id = categories[i].id
        if (shownPage === id) return
        shownPage = id
        const component = Qt.createComponent("TV.SettingsApp", files[id])
        if (component.status === Component.Error) { console.warn(component.errorString()); return }
        detail.sourceComponent = null
        detail.page = component
        detail.sourceComponent = stackComponent
    }
    // Asks for a PIN once per start, when settings are protected or a child is watching.
    function gate() {
        if (gateChecked || !App.profilesLoaded || !Settings.available || !App.activeId) return
        gateChecked = true
        const needed = App.canLock && (Settings.values["parental.require_pin_for_settings"] === true || App.profile && App.profile.kids === true)
        if (needed) App.askAdult(() => root.unlocked = true, () => Qt.quit())
        else unlocked = true
    }
    Connections { target: App; function onProfilesLoadedChanged() { root.gate() } function onActiveIdChanged() { root.gate() } }
    Connections { target: Settings; function onValuesChanged() { root.gate() } }
    Timer { interval: 4000; running: !root.gateChecked; onTriggered: { root.gateChecked = true; root.unlocked = true } }   // never locked out by a missing service
    Connections {
        target: App.apps
        function onSignalReceived(name, args) {
            if (name !== "OptionsReceived" || args[0] !== "settings") return
            try { const page = JSON.parse(args[1]).page; if (page) root.open(page) } catch (e) {}
        }
    }

    FocusScope {
        id: body
        anchors.fill: parent
        focus: true
        opacity: root.unlocked ? 1 : 0
        enabled: root.unlocked
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        onEnabledChanged: if (enabled) (detail.wanted ? detail : menu).forceActiveFocus()

        TvText { id: heading; x: Theme.marginX + 28; y: Theme.marginY + 6; text: "Settings"; kind: "title" }
        ListView {
            id: menu
            x: Theme.marginX
            y: heading.y + heading.height + 28
            width: 520
            height: parent.height - y - Theme.marginY
            focus: true
            clip: true
            model: root.categories
            spacing: 4
            boundsBehavior: Flickable.StopAtBounds
            keyNavigationEnabled: true
            highlightMoveDuration: Theme.normal
            highlightMoveVelocity: -1
            highlightResizeDuration: 0
            highlightResizeVelocity: -1
            preferredHighlightBegin: 160
            preferredHighlightEnd: height - 160
            highlightRangeMode: ListView.ApplyRange
            onCurrentIndexChanged: later.restart()
            onActiveFocusChanged: if (activeFocus) detail.wanted = false
            Keys.onRightPressed: detail.enter()
            Keys.onBackPressed: event => { if (!event.isAutoRepeat) Qt.quit() }
            delegate: Focusable {
                id: item
                required property int index
                required property var modelData
                readonly property bool chosen: menu.currentIndex === index
                width: menu.width
                height: Math.max(76, Theme.body * 2.4)
                Accessible.name: modelData.name
                onActiveFocusChanged: if (activeFocus) menu.currentIndex = index
                onActivated: detail.enter()
                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radius
                    color: item.focused ? Theme.focusFill : Theme.surfaceStrong
                    border.width: item.focused ? Theme.focusBorder : 0
                    border.color: Theme.ringColor
                    opacity: item.focused || item.chosen ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Theme.fast } }
                }
                Icon { x: 28; anchors.verticalCenter: parent.verticalCenter; name: item.modelData.icon; size: 36; filled: item.focused; color: item.focused ? Theme.focusText : Theme.text }
                TvText { x: 88; width: parent.width - 108; anchors.verticalCenter: parent.verticalCenter; text: item.modelData.name; color: item.focused ? Theme.focusText : Theme.text }
            }
        }
        // Moving through the menu quickly must not build every page on the way.
        Timer { id: later; interval: 140; onTriggered: root.show(menu.currentIndex) }

        Loader {
            id: detail
            property Component page
            property bool wanted: false
            function enter() {
                if (later.running) { later.stop(); root.show(menu.currentIndex) }
                forceActiveFocus()
            }
            x: 700
            y: Theme.marginY
            width: parent.width - x - Theme.marginX
            height: parent.height - y - Theme.marginY
            onActiveFocusChanged: if (activeFocus) wanted = true
            Keys.onLeftPressed: event => { if (App.stack && App.stack.depth > 1) App.stack.pop(); else menu.forceActiveFocus() }
        }
        Component {
            id: stackComponent
            PageStack {
                id: stack
                focus: true
                initial: detail.page
                Component.onCompleted: App.stack = stack
                onExitRequested: menu.forceActiveFocus()
            }
        }
    }

    // The very edge of the picture, for setting the picture size.
    Item {
        anchors.fill: parent
        visible: App.framing
        Rectangle { anchors.fill: parent; color: "transparent"; border.width: 6; border.color: Theme.accent }
    }

    Item {
        id: dialogs
        anchors.fill: parent
        property var onChoice: null
        property var onText: null
        property var onPin: null
        property var onPinCancelled: null
        property alias dialog: dialog
        function choose(title, options, current, callback, message) { onChoice = callback; dialog.choose(title, options, current, message) }
        function ask(title, message, options, callback) { onChoice = callback || null; dialog.ask(title, message, options) }
        function edit(title, value, options, callback) { onText = callback; entry.edit(title, value, options) }
        function pin(title, message, check, cancelled) { onPin = check; onPinCancelled = cancelled || null; pinEntry.ask(title, message) }
        Dialog {
            id: dialog
            onChosen: (index, option) => { const f = dialogs.onChoice; dialogs.onChoice = null; if (f) f(index, option) }
            onDismissed: { const f = dialogs.onChoice; dialogs.onChoice = null; if (f) f(-1, null) }
        }
        TextEntry { id: entry; onAccepted: text => { if (dialogs.onText) dialogs.onText(text) } }
        PinEntry {
            id: pinEntry
            scrim: Theme.veil
            onEntered: value => dialogs.onPin(value, (ok, message) => ok ? pinEntry.succeed() : pinEntry.fail(message || "Wrong PIN"))
            onDismissed: if (dialogs.onPinCancelled) dialogs.onPinCancelled()
        }
    }
}
