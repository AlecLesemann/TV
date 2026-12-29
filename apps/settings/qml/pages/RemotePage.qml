import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Remote and keys"
    property string learning: ""            // canonical key being taught
    property var devices: []
    readonly property var icons: ({remote: "television-simple", infrared: "broadcast", gamepad: "game-controller", cec: "television", keyboard: "keyboard", mouse: "mouse"})
    readonly property var kinds: ({remote: "Remote", infrared: "Infrared receiver", gamepad: "Game controller", cec: "TV remote over HDMI", keyboard: "Keyboard or air mouse", mouse: "Mouse"})
    readonly property var buttons: [
        ["ok", "OK"], ["back", "Back"], ["home", "Home"], ["menu", "Menu"], ["up", "Up"], ["down", "Down"], ["left", "Left"], ["right", "Right"],
        ["play_pause", "Play or pause"], ["stop", "Stop"], ["rewind", "Rewind"], ["fast_forward", "Fast forward"], ["previous", "Previous"], ["next", "Next"],
        ["volume_up", "Volume up"], ["volume_down", "Volume down"], ["mute", "Mute"], ["search", "Search"], ["quick_settings", "Quick settings"], ["power", "Power"],
        ["none", "Nothing (switch a button off)"]]
    busy: learning !== ""

    function load() { App.input.json("ListDevices", [], (l, e) => { if (!e) { devices = l; model.sync(l, "id") } }) }
    function teach() {
        App.choose("What should the button do?", buttons.map(b => ({text: b[1], key: b[0]})), -1, (i, o) => {
            if (!o) return
            App.input.call("Learn", [""], (r, e) => { if (e) App.report(r, e); else { learning = o.key; App.ask("Press the button now", "On any remote, controller or keyboard. Waiting for 10 seconds.", ["Cancel"], () => learning = "") } })
        })
    }
    function learned(device, code) {
        if (!learning) return
        const key = learning
        learning = ""
        App.host.dialog.close()
        if (code === 0) { App.ask("No button was pressed", "If you did press one, the remote may need a new battery, or it only works by infrared and needs a receiver.", ["OK"]); return }
        const d = devices.find(x => x.id === device)
        const mapping = Object.assign({}, d ? d.mapping : {})
        mapping[code] = key
        App.input.call("SetMapping", [device, mapping], (r, e) => {
            if (e) App.report(r, e)
            else App.toast("Button saved: " + buttons.find(b => b[0] === key)[1], "check")
        })
    }
    Component.onCompleted: load()
    Connections {
        target: App.input
        function onAvailableChanged() { page.load() }
        function onSignalReceived(name, args) {
            if (name === "DevicesChanged") page.load()
            else if (name === "Learned") page.learned(args[0], args[1])
        }
    }
    KeyedModel { id: model }

    Line {
        icon: "magic-wand"
        title: "Teach a button"
        description: "Make any button on any remote do what you want. An infrared remote works too, once a USB receiver is plugged in."
        enabled: App.input.available
        onActivated: page.teach()
    }
    Heading { text: model.count ? "Connected" : "" }
    Repeater {
        model: model
        Line {
            required property string entry
            readonly property var dev: JSON.parse(entry)
            readonly property int taught: Object.keys(dev.mapping || {}).length
            icon: page.icons[dev.kind] || "keyboard"
            title: dev.name
            description: page.kinds[dev.kind] || ""
            kind: taught ? "link" : "info"
            value: taught ? taught + (taught === 1 ? " taught button" : " taught buttons") : ""
            onActivated: if (taught) App.ask(dev.name, "Taught: " + Object.values(dev.mapping).map(k => (page.buttons.find(b => b[0] === k) || ["", k])[1]).join(", "),
                                             [{text: "Forget taught buttons", go: true, danger: true}, {text: "Cancel"}], (i, o) => { if (o && o.go) App.input.call("SetMapping", [dev.id, "{}"], App.report) })
        }
    }
    Heading { text: "Holding a button" }
    Line {
        icon: "timer"
        kind: "slider"
        title: "Wait before repeating"
        from: 200; to: 1000; step: 50; suffix: " ms"
        number: Settings.values["remote.repeat_delay_ms"] || 400
        onMoved: next => Settings.set("remote.repeat_delay_ms", next)
    }
    Line {
        icon: "gauge"
        kind: "slider"
        title: "Repeat speed"
        from: 5; to: 40; step: 1; suffix: " a second"
        number: Settings.values["remote.repeat_rate"] || 14
        onMoved: next => Settings.set("remote.repeat_rate", next)
    }
    Heading { text: "TV over HDMI" }
    Line {
        icon: "television"
        kind: "toggle"
        title: "Switch the TV on and off together"
        description: App.input.props.CecAvailable ? "" : "Needs an HDMI-CEC adapter. This computer has none connected."
        checked: Settings.values["power.cec_control"] === true
        onToggled: next => Settings.set("power.cec_control", next)
    }
    Heading { note: true; text: "Hold OK for Menu, hold Home for quick settings, and hold Back to go home. On a keyboard: Enter, Esc and the Windows key are OK, Back and Home." }
}
