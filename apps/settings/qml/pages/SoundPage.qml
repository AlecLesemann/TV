import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Sound"
    property var outputs: []
    readonly property var current: outputs.find(o => o.default) || null
    function load() { App.audio.json("List", [], (l, e) => { if (!e) outputs = l }) }
    Component.onCompleted: load()
    Connections { target: App.audio; function onAvailableChanged() { page.load() } }
    Connections { target: Settings; function onValuesChanged() { reload.restart() } }
    Timer { id: reload; interval: 900; onTriggered: page.load() }
    Timer { interval: 3000; repeat: true; running: page.activeFocus; onTriggered: page.load() }

    Line {
        icon: App.audio.props.Muted ? "speaker-slash" : "speaker-high"
        kind: "slider"
        title: "Volume"
        description: App.audio.props.Muted ? "Muted" : ""
        number: App.audio.props.Volume === undefined ? Settings.values["audio.volume"] : App.audio.props.Volume
        onMoved: next => App.audio.call("SetVolume", [next])
    }
    Line {
        icon: "speaker-hifi"
        title: "Play sound on"
        value: Settings.values["audio.output"] === "auto" ? "Automatic" + (page.current ? ": " + page.current.name : "") : page.current ? page.current.name : "Nothing connected"
        onActivated: {
            const options = [{text: "Automatic", id: "auto", description: "A Bluetooth speaker when one is connected, otherwise the TV"}].concat(page.outputs.map(o => ({text: o.name, id: o.id})))
            const now = Math.max(0, options.findIndex(o => o.id === Settings.values["audio.output"]))
            App.choose("Play sound on", options, now, (i, o) => { if (o) App.audio.call("SetDefault", [o.id], App.report) })
        }
    }
    SoundCheck { id: chime; onFailed: App.report("", {message: "The test sound didn't play. Try another output."}) }
    Line {
        icon: "waveform"
        title: "Play a test sound"
        description: "Left, then right, then both."
        kind: "plain"
        onActivated: chime.play()
    }
    Heading { text: "Home cinema" }
    Line {
        icon: "speaker-simple-high"
        kind: "toggle"
        title: "Surround sound"
        description: "Send 5.1 channels. Turn on only if a surround system is connected."
        checked: Settings.values["audio.surround"] === true
        onToggled: next => Settings.set("audio.surround", next)
    }
    Line {
        icon: "waveform"
        kind: "toggle"
        title: "Send Dolby and DTS untouched"
        description: "For your own films. The receiver decodes the sound, so the volume keys here have no effect on it."
        checked: Settings.values["audio.passthrough"] === true
        onToggled: next => Settings.set("audio.passthrough", next)
    }
}
