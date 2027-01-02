import QtQuick
import TV.System
import TV.UI

FocusScope {
    id: root
    signal done()
    signal power()
    signal profiles()
    signal pictureOff()
    signal screenshot()

    function openSettings(page) { root.done(); Tv.open("settings", page ? {page: page} : {}) }
    readonly property var timers: [0, 15, 30, 60, 90, 120, -1]
    function timerText(m) { return m === 0 ? "Off" : m < 0 ? "When the video ends" : m < 60 ? m + " minutes" : m === 60 ? "1 hour" : m / 60 + " hours" }
    readonly property var sink: Tv.sinks.find(s => s.default) || null
    readonly property int linked: Tv.bluetooth.filter(d => d.connected).length

    Rectangle {
        id: panel
        width: Math.max(720, footer.implicitWidth + 96)
        anchors { top: parent.top; bottom: parent.bottom; right: parent.right; margins: 32 }
        radius: Theme.radiusLarge
        color: Theme.bgRaised
        border.width: Theme.highContrast ? 3 : 1
        border.color: Theme.line
        MouseArea { anchors.fill: parent }
        transform: Translate {
            id: slide
            x: 80
            NumberAnimation on x { to: 0; duration: Theme.normal; easing.type: Theme.easing }
        }
        TvText { id: time; x: 52; y: 40; text: Clock.time; kind: "title" }
        TvText { id: date; x: 52; y: time.y + time.implicitHeight; text: Clock.date; muted: true }

        TvList {
            id: list
            anchors { left: parent.left; right: parent.right; top: parent.top; bottom: footer.top; leftMargin: 24; rightMargin: 24; topMargin: date.y + date.implicitHeight + 28; bottomMargin: 20 }
            focus: true
            clip: true
            spacing: 6
            KeyNavigation.down: footer
            model: [
                {id: "volume"}, {id: "output"}, {id: "network"}, {id: "bluetooth"}, {id: "timer"}, {id: "night"}, {id: "dim"}, {id: "blank"}, {id: "shot"}
            ].filter(r => r.id !== "output" || Tv.sinks.length > 1)
             .concat(Tv.running.map(a => ({id: "close", app: a})))
             .concat([{id: "settings"}])
            delegate: SettingRow {
                required property int index
                required property var modelData
                readonly property string row: modelData.id
                width: list.width
                onActiveFocusChanged: if (activeFocus) list.currentIndex = index
                kind: row === "volume" || row === "dim" ? "slider" : row === "night" ? "toggle" : row === "blank" || row === "shot" ? "plain" : "link"
                icon: ({volume: Tv.muted || Tv.volume === 0 ? "speaker-slash" : "speaker-high", output: "monitor-play", network: Tv.networkIcon,
                        bluetooth: "bluetooth", timer: "moon", night: "sun-horizon", dim: "circle-half", blank: "monitor", shot: "camera", close: "x-circle", settings: "gear"})[row] || ""
                title: ({volume: Tv.muted ? "Muted" : "Volume", output: "Sound output", network: "Network", bluetooth: "Bluetooth",
                         timer: "Sleep timer", night: "Night light", dim: "Dim the picture", blank: "Picture off, sound on", shot: "Take a screenshot", settings: "All settings"})[row] || "Close " + modelData.app.name
                value: row === "output" ? (root.sink ? root.sink.name : "") : row === "network" ? Tv.networkText
                     : row === "bluetooth" ? (root.linked ? root.linked + " connected" : "") : row === "timer" ? root.timerText(Tv.sleepTimer) : ""
                number: row === "dim" ? Settings.values["comfort.dim"] : Tv.volume
                to: row === "dim" ? 80 : 100
                step: row === "dim" ? 10 : 5
                checked: row === "night" && Settings.values["comfort.night_light"] === true
                onToggled: next => Settings.set("comfort.night_light", next)
                enabled: row !== "volume" || Tv.audioAvailable
                onMoved: next => row === "dim" ? Settings.set("comfort.dim", next) : Tv.setVolume(next)
                onActivated: {
                    if (row === "volume") Tv.toggleMute()
                    else if (row === "output") outputs.choose("Sound output", Tv.sinks.map(s => s.name), Tv.sinks.indexOf(root.sink))
                    else if (row === "network" || row === "bluetooth") root.openSettings(row)
                    else if (row === "timer") sleeper.choose("Sleep timer", root.timers.map(root.timerText), root.timers.indexOf(Tv.sleepTimer))
                    else if (row === "blank") { root.done(); root.pictureOff() }
                    else if (row === "shot") { root.done(); root.screenshot() }
                    else if (row === "night" || row === "dim") return
                    else if (row === "close") { Tv.closeApp(modelData.app.id); list.currentIndex = 0 }
                    else root.openSettings("")
                }
            }
        }
        Row {
            id: footer
            anchors { bottom: parent.bottom; bottomMargin: 36; horizontalCenter: parent.horizontalCenter }
            spacing: 24
            // A Row is not a focus scope; send the focus to the button used last.
            property Item last: people
            onActiveFocusChanged: if (activeFocus) last.forceActiveFocus()
            TvButton { id: people; icon: "users"; text: "Profiles"; onActivated: root.profiles(); KeyNavigation.right: sleepButton; KeyNavigation.up: list; onFocusedChanged: if (focused) footer.last = this }
            TvButton { id: sleepButton; icon: "moon"; text: "Sleep"; onActivated: { root.done(); Tv.sleep() } KeyNavigation.right: powerButton; KeyNavigation.up: list; onFocusedChanged: if (focused) footer.last = this }
            TvButton { id: powerButton; icon: "power"; text: "Power"; onActivated: root.power(); KeyNavigation.up: list; onFocusedChanged: if (focused) footer.last = this }
        }
    }
    Dialog { id: outputs; onChosen: index => Tv.setSink(Tv.sinks[index].id) }
    Dialog { id: sleeper; onChosen: index => root.timers[index] < 0 ? Tv.sleepAfterVideo() : Tv.setSleepTimer(root.timers[index]) }
}
