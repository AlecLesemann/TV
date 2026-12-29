import QtQuick
import TV.System
import TV.UI

// First start, with only a remote or a keyboard. Steps that don't apply are skipped, every step but the welcome can be
// left with Back, and none of them can trap the viewer: each has a way on without completing it.
Modal {
    id: root
    dismissable: false
    scrim: "transparent"
    property string step: "welcome"
    property var visited: []
    readonly property var steps: ["welcome", "network", "timezone", "picture", "sound", "name", "apps", "browser", "done"]
    readonly property var browser: Tv.apps.find(a => a.kind === "runtime") || null
    readonly property var choices: Tv.available
    property var picked: ({})
    property string trying: ""

    function applies(s) {
        if (s === "network") return Tv.network.state !== "online"
        if (s === "sound") return Tv.audioAvailable
        if (s === "name") return Tv.profile !== null
        if (s === "apps") return choices.length > 0
        if (s === "browser") return browser !== null && !browser.installed && Tv.progress[browser.id] === undefined && Tv.network.state === "online"
        return true
    }
    function next() {
        let i = steps.indexOf(step) + 1
        while (i < steps.length - 1 && !applies(steps[i])) i++
        visited = visited.concat([step])
        enter(steps[i])
    }
    function back() {
        if (!visited.length) return
        const to = visited[visited.length - 1]
        visited = visited.slice(0, -1)
        enter(to)
    }
    function enter(s) { trying = ""; step = s; if (s === "network") Tv.scanWifi() }
    function join(ssid, secret) {
        trying = ssid
        Tv.connectWifi(ssid, secret, e => { if (e) failed(ssid, e.message) })
    }
    function failed(ssid, reason) { trying = ""; problem.ask("Couldn't connect to " + ssid, reason || "Check the password and try again.", ["OK"]) }

    Keys.onPressed: event => {
        event.accepted = true
        if (event.key === Qt.Key_Back && !event.isAutoRepeat) back()
    }
    // Plugging in a cable or joining a network moves on by itself.
    Connections {
        target: Tv
        function onWifiFailed(ssid, reason) { if (root.trying) root.failed(ssid, reason) }
        function onNetworkChanged() { if (Tv.network.state === "online" && root.step === "network") arrived.restart() }
    }
    Timer { id: arrived; interval: 900; onTriggered: if (root.step === "network" && Tv.network.state === "online") root.next() }

    Rectangle { anchors.fill: parent; anchors.margins: -400; color: Theme.bg }
    Backdrop {
        anchors.fill: parent
        anchors.margins: -200
        tint: ({welcome: "#7a4524", network: "#24407a", timezone: "#1f5a5e", picture: "#2d3f8f", sound: "#6e2f45", name: "#5a2f6e", apps: "#24407a", browser: "#1f5a5e", done: "#7a4524"})[root.step]
    }
    Loader {
        id: page
        anchors.fill: parent
        focus: true
        sourceComponent: ({welcome: welcome, network: network, timezone: timezone, picture: picture, sound: sound, name: name, apps: apps, browser: terms, done: done})[root.step]
        onLoaded: { item.forceActiveFocus(); appear.restart() }
        NumberAnimation { id: appear; target: page; property: "opacity"; from: 0; to: 1; duration: Theme.normal }
    }
    Row {
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: Theme.marginY }
        spacing: 12
        visible: root.step !== "welcome" && root.step !== "done"
        Repeater {
            model: root.steps.length - 2
            Rectangle {
                required property int index
                readonly property bool here: root.steps[index + 1] === root.step
                width: here ? 40 : 12; height: 12; radius: 6
                color: here ? Theme.text : "#59ffffff"
            }
        }
    }

    // A few large words and one or two buttons.
    component Words: FocusScope {
        id: w
        property string title
        property string text
        property string action
        property string second
        signal activated()
        signal secondary()
        Column {
            x: Theme.marginX * 1.5
            anchors.verticalCenter: parent.verticalCenter
            width: 1160
            spacing: 32
            TvText { text: w.title; kind: "display"; width: parent.width; wrapMode: Text.WordWrap; maximumLineCount: 3 }
            TvText { text: w.text; visible: text !== ""; muted: true; width: 940; wrapMode: Text.WordWrap; maximumLineCount: 7; lineHeight: 1.3; font.weight: Font.Medium }
            Item { width: 1; height: 8 }
            Row {
                spacing: 20
                TvButton { id: a; focus: true; primary: true; text: w.action; onActivated: w.activated(); KeyNavigation.right: b.visible ? b : null }
                TvButton { id: b; text: w.second; visible: text !== ""; onActivated: w.secondary() }
            }
        }
    }
    // A heading, content under it, and buttons along the bottom.
    component Sheet: FocusScope {
        id: sheet
        property string title
        property string text
        property string action: "Continue"
        property string second
        property Item body
        readonly property alias primary: first
        property real contentTop: words.y + words.height + 36
        property real contentHeight: buttons.y - contentTop - 28
        signal activated()
        signal secondary()
        Column {
            id: words
            x: Theme.marginX * 1.5
            y: 84
            width: parent.width - 2 * x
            spacing: 10
            TvText { text: sheet.title; kind: "title"; width: parent.width }
            TvText { text: sheet.text; muted: true; width: Math.min(1300, parent.width); wrapMode: Text.WordWrap; maximumLineCount: 3; font.weight: Font.Medium; lineHeight: 1.25 }
        }
        Row {
            id: buttons
            x: Theme.marginX * 1.5
            anchors { bottom: parent.bottom; bottomMargin: 120 }
            spacing: 20
            TvButton { id: first; primary: true; text: sheet.action; onActivated: sheet.activated(); KeyNavigation.right: other.visible ? other : null; Keys.onUpPressed: if (sheet.body) sheet.body.forceActiveFocus() }
            TvButton { id: other; text: sheet.second; visible: text !== ""; onActivated: sheet.secondary(); Keys.onUpPressed: if (sheet.body) sheet.body.forceActiveFocus() }
        }
    }

    Component {
        id: welcome
        Words {
            title: "Welcome to your TV"
            text: "This takes about two minutes. Use the arrows and OK on your remote, or the arrow keys and Enter on a keyboard."
            action: "Get started"
            onActivated: root.next()
        }
    }
    Component {
        id: network
        Sheet {
            id: net
            readonly property bool online: Tv.network.state === "online"
            title: online ? "You're connected" : "Connect to the internet"
            text: online ? "Using " + (Tv.network.kind === "wifi" ? Tv.network.ssid : "the network cable") + "."
                : root.trying ? "Connecting to " + root.trying + "."
                : Tv.network.state === "limited" ? "There is a connection, but the internet can't be reached through it."
                : Tv.networks.length ? "Choose your Wi-Fi, or plug in a network cable." : "Plug in a network cable. No Wi-Fi was found, and this PC may not have it."
            action: online ? "Continue" : "Skip for now"
            second: "Search for Wi-Fi again"
            body: list.count ? list : null
            onActivated: root.next()
            onSecondary: Tv.scanWifi()
            Component.onCompleted: list.count ? list.focus = true : primary.focus = true
            TvList {
                id: list
                x: Theme.marginX * 1.5 - 28
                y: net.contentTop
                width: 1000
                height: net.contentHeight
                clip: true
                model: KeyedModel { key: "ssid"; items: Tv.networks }
                Keys.onDownPressed: net.primary.forceActiveFocus()
                // The first results usually arrive after the page.
                property bool seen: count > 0
                onSeenChanged: if (seen && !net.online && !root.trying) { currentIndex = 0; forceActiveFocus() } else if (!seen && activeFocus) net.primary.forceActiveFocus()
                delegate: SettingRow {
                    required property int index
                    required property var modelData
                    width: list.width
                    icon: modelData.strength > 66 ? "wifi-high" : modelData.strength > 33 ? "wifi-medium" : "wifi-low"
                    title: modelData.ssid
                    value: modelData.active ? "Connected" : modelData.secure ? "Password" : "Open"
                    busy: root.trying === modelData.ssid
                    onActiveFocusChanged: if (activeFocus) list.currentIndex = index
                    onActivated: {
                        if (modelData.active) root.next()
                        else if (modelData.secure && !modelData.saved) { password.ssid = modelData.ssid; password.edit("Password for " + modelData.ssid, "", {password: true, minLength: 8, done: "Connect"}) }
                        else root.join(modelData.ssid, "")
                    }
                }
            }
        }
    }
    Component {
        id: timezone
        Sheet {
            id: zone
            readonly property var zones: TimeZones.list()
            title: "Where are you?"
            text: "This sets the clock. It is " + Clock.time + " with the zone chosen now."
            body: zoneList
            onActivated: root.next()
            Component.onCompleted: { zoneList.currentIndex = Math.max(0, zones.findIndex(z => z.id === Clock.zone)); zoneList.positionViewAtIndex(zoneList.currentIndex, ListView.Center); zoneList.focus = true }
            TvList {
                id: zoneList
                x: Theme.marginX * 1.5 - 28
                y: zone.contentTop
                width: 1000
                height: zone.contentHeight
                clip: true
                model: zone.zones
                Keys.onRightPressed: zone.primary.forceActiveFocus()
                Keys.onDownPressed: zone.primary.forceActiveFocus()
                delegate: SettingRow {
                    required property int index
                    required property var modelData
                    width: zoneList.width
                    kind: "info"
                    icon: modelData.id === Clock.zone ? "check" : "globe-hemisphere-west"
                    title: modelData.name
                    value: TimeZones.format(Clock.now, modelData.id, "h:mm AP")
                    onActiveFocusChanged: if (activeFocus) zoneList.currentIndex = index
                    onActivated: { Settings.set("system.timezone", modelData.id); root.next() }
                }
            }
        }
    }
    Component {
        id: picture
        FocusScope {
            id: pic
            readonly property int inset: Number(Settings.values["display.overscan_percent"]) || 0
            function change(d) { const n = Math.max(0, Math.min(10, inset + d)); if (n !== inset) Settings.set("display.overscan_percent", n) }
            // One bracket in each corner of the picture.
            Repeater {
                model: 4
                Item {
                    required property int index
                    width: 120; height: 120
                    x: index % 2 ? pic.width - width : 0
                    y: index > 1 ? pic.height - height : 0
                    rotation: [0, 90, 270, 180][index]
                    Rectangle { width: 120; height: 10; color: Theme.accent }
                    Rectangle { width: 10; height: 120; color: Theme.accent }
                }
            }
            Column {
                anchors.centerIn: parent
                spacing: 28
                TvText { text: "Can you see all four corners?"; kind: "title"; anchors.horizontalCenter: parent.horizontalCenter }
                TvText {
                    width: 1000
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    muted: true
                    lineHeight: 1.25
                    text: "Some TVs cut off the edges. If an orange corner is missing, make the picture smaller until all four are complete."
                }
                SettingRow {
                    id: size
                    width: 900
                    kind: "slider"
                    icon: "frame-corners"
                    title: "Picture size"
                    from: 80; to: 100; step: 2
                    number: 100 - pic.inset * 2
                    onMoved: n => pic.change((number - n) / 2)
                    KeyNavigation.down: ok
                }
                TvButton { id: ok; focus: true; primary: true; text: "Yes, continue"; anchors.horizontalCenter: parent.horizontalCenter; onActivated: root.next(); KeyNavigation.up: size }
            }
        }
    }
    Component {
        id: sound
        Sheet {
            id: snd
            readonly property var sink: Tv.sinks.find(s => s.default) || null
            title: "Check the sound"
            text: "Play the test sound: a note on the left, one on the right, then both."
            body: rows
            onActivated: root.next()
            Component.onCompleted: rows.focus = true
            FocusScope {
                id: rows
                x: Theme.marginX * 1.5 - 28
                y: snd.contentTop
                width: 1000
                height: snd.contentHeight
                Column {
                    width: parent.width
                    spacing: 6
                    SettingRow { id: play; width: rows.width; focus: true; icon: "speaker-high"; title: "Play the test sound"; busy: chime.playing; onActivated: chime.play(); KeyNavigation.down: level }
                    SettingRow { id: level; width: rows.width; kind: "slider"; icon: "speaker-low"; title: "Volume"; number: Tv.volume; onMoved: n => Tv.setVolume(n); Keys.onDownPressed: output.visible ? output.forceActiveFocus() : snd.primary.forceActiveFocus() }
                    SettingRow { id: output; width: rows.width; visible: Tv.sinks.length > 1; icon: "monitor-play"; title: "Sound output"; value: snd.sink ? snd.sink.name : ""; KeyNavigation.up: level; onActivated: outputs.choose("Sound output", Tv.sinks.map(s => s.name), Tv.sinks.indexOf(snd.sink)); Keys.onDownPressed: snd.primary.forceActiveFocus() }
                }
            }
        }
    }
    Component {
        id: name
        Words {
            title: "What should the TV call you?"
            text: Tv.profile ? "Your profile is named " + Tv.profile.name + ". It keeps your history, settings and sign-ins apart from everyone else's. You can add more people later." : ""
            action: "Continue"
            second: "Change name"
            onActivated: root.next()
            onSecondary: naming.edit("Your name", Tv.profile ? Tv.profile.name : "", {minLength: 1, maxLength: 24, capitalise: true})
        }
    }
    Component {
        id: apps
        Sheet {
            id: pick
            readonly property int count: Object.keys(root.picked).filter(k => root.picked[k]).length
            title: "Choose your apps"
            text: "Pick what you use. You can add or remove apps at any time."
            action: count ? "Add " + count + (count === 1 ? " app" : " apps") : "Skip for now"
            body: grid
            onActivated: {
                for (const a of root.choices) if (root.picked[a.id]) Tv.install(a.id)
                root.picked = {}
                root.next()
            }
            Component.onCompleted: grid.focus = true
            // Clips scrolled rows, with room at the sides for the enlarged tile and its ring.
            Item {
                x: Theme.marginX * 1.5 - 30
                y: pick.contentTop
                width: parent.width - 2 * Theme.marginX * 1.5 + 60
                height: pick.contentHeight
                clip: true
                GridView {
                    id: grid
                    readonly property int columns: 5
                    x: 16
                    width: parent.width - 32
                    height: parent.height
                    topMargin: 14
                    cellWidth: Math.floor(width / columns)
                    cellHeight: (cellWidth - 28) * 9 / 16 + 54 + 28
                    boundsBehavior: Flickable.StopAtBounds
                    highlightMoveDuration: Theme.fast
                    keyNavigationEnabled: true
                    model: KeyedModel { items: root.choices }
                    Keys.onDownPressed: pick.primary.forceActiveFocus()
                    delegate: FocusScope {
                        id: cell
                        required property int index
                        required property var modelData
                        readonly property bool on: root.picked[modelData.id] === true
                        width: grid.cellWidth
                        height: grid.cellHeight
                        AppTile {
                            id: choice
                            focus: true
                            x: 14
                            width: parent.width - 28
                            hasMenu: false
                            app: Object.assign({}, cell.modelData, {state: "", installed: true})
                            Accessible.name: cell.modelData.name + (cell.on ? ", chosen" : "")
                            onActiveFocusChanged: if (activeFocus) grid.currentIndex = cell.index
                            onActivated: { const p = Object.assign({}, root.picked); p[cell.modelData.id] = !cell.on; root.picked = p }
                            Rectangle {
                                x: parent.width - width - 12
                                y: 12
                                width: 44; height: 44; radius: 22
                                color: cell.on ? Theme.accent : "#99060810"
                                border.width: cell.on ? 0 : 3
                                border.color: "#ccffffff"
                                Icon { visible: cell.on; anchors.centerIn: parent; name: "check"; size: 28; color: Theme.accentText }
                            }
                        }
                    }
                }
            }
        }
    }
    Component {
        id: terms
        Words {
            readonly property var paper: root.browser && root.browser.terms || {}
            readonly property string maker: root.browser ? root.browser.name : ""
            title: "Streaming needs " + maker
            text: "Netflix, YouTube and other services run in " + maker + ", which is downloaded from its maker and kept up to date. By continuing you accept the "
                  + (paper.name || "maker's terms") + "." + (paper.url ? " Read them on your phone or computer at " + paper.url : "")
            action: "Accept and download"
            second: "Not now"
            onActivated: { Tv.install(root.browser.id); root.next() }
            onSecondary: root.next()
        }
    }
    Component {
        id: done
        Words {
            title: Tv.profile ? "You're all set, " + Tv.profile.name : "You're all set"
            text: "Home always brings you back here, and holding it opens quick settings. Press Menu on an app to move or remove it."
            action: "Start watching"
            onActivated: Settings.set("system.setup_complete", true)
        }
    }
    SoundCheck { id: chime; onFailed: problem.ask("The test sound didn't play", "Try another sound output, or continue and check it later in Settings.", ["OK"]) }
    TextEntry { id: password; property string ssid; onAccepted: text => root.join(ssid, text) }
    TextEntry { id: naming; onAccepted: text => { if (Tv.profile) Tv.updateProfile(Tv.profile.id, {name: text.trim()}, e => { if (e) problem.ask("Couldn't save the name", e.message, ["OK"]) }) } }
    Dialog { id: outputs; onChosen: index => Tv.setSink(Tv.sinks[index].id) }
    Dialog { id: problem }
}
