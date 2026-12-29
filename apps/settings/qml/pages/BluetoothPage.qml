import QtQuick
import TV.UI
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Bluetooth"
    property var status: ({available: false, enabled: false, scanning: false})
    property string pairing: ""
    property string pin: ""
    property var names: ({})
    busy: status.scanning === true || pairing !== ""
    readonly property var icons: ({remote: "television-simple", gamepad: "game-controller", keyboard: "keyboard", mouse: "mouse", audio: "speaker-hifi", phone: "device-mobile", computer: "laptop"})

    function loadStatus() { App.bluetooth.json("Status", [], (s, e) => { if (!e) status = s }) }
    function loadDevices() {
        App.bluetooth.json("Devices", [], (list, e) => {
            if (e) return
            const n = {}
            for (const d of list) n[d.id] = d.name
            names = n
            paired.sync(list.filter(d => d.paired), "id")
            found.sync(list.filter(d => !d.paired), "id")
            if (pairing && list.some(d => d.id === pairing && d.connected)) { pairing = ""; pin = "" }
        })
    }
    Component.onCompleted: { loadStatus(); loadDevices() }
    Component.onDestruction: App.bluetooth.call("SetScanning", [false])
    Connections {
        target: App.bluetooth
        function onAvailableChanged() { page.loadStatus(); page.loadDevices() }
        function onSignalReceived(name, args) {
            if (name === "StatusChanged") page.status = JSON.parse(args[0])
            else if (name === "DevicesChanged") page.loadDevices()
            else if (name === "PairingPin") page.pin = args[1]
            else if (name === "PairFailed") { page.pairing = ""; page.pin = ""; App.ask("Couldn't pair " + (page.names[args[0]] || "the device"), args[1], ["OK"]) }
        }
    }
    KeyedModel { id: paired }
    KeyedModel { id: found }

    Heading { note: true; text: page.status.available ? "" : "No Bluetooth adapter found. Plug a USB Bluetooth adapter into the computer to use Bluetooth remotes, speakers and controllers." }
    Line {
        visible: page.status.available
        icon: "bluetooth"
        kind: "toggle"
        title: "Bluetooth"
        checked: page.status.enabled
        onToggled: next => App.bluetooth.call("SetEnabled", [next], App.report)
    }
    Line {
        visible: page.status.available && page.status.enabled
        icon: "plus-circle"
        title: page.status.scanning ? "Stop looking" : "Add a device"
        description: page.status.scanning ? "Put the device in pairing mode. It appears below." : ""
        kind: "plain"
        onActivated: App.bluetooth.call("SetScanning", [!page.status.scanning], App.report)
    }
    Heading { note: true; text: page.pin ? "Pairing code: " + page.pin + ". Check that the device shows the same code, or type it on the device and press Enter." : "" }
    Heading { text: found.count && page.status.scanning ? "Found" : "" }
    Repeater {
        model: found
        Line {
            required property string entry
            readonly property var dev: JSON.parse(entry)
            visible: page.status.scanning || page.pairing === dev.id
            icon: page.icons[dev.kind] || "bluetooth"
            title: dev.name
            value: page.pairing === dev.id ? "Pairing…" : "Pair"
            busy: page.pairing === dev.id
            onActivated: {
                if (page.pairing) return
                page.pairing = dev.id
                App.bluetooth.call("Pair", [dev.id], (r, e) => { if (e) { page.pairing = ""; App.report(r, e) } })
            }
        }
    }
    Heading { text: paired.count ? "Your devices" : "" }
    Repeater {
        model: paired
        Line {
            required property string entry
            readonly property var dev: JSON.parse(entry)
            icon: page.icons[dev.kind] || "bluetooth"
            title: dev.name
            value: (dev.connected ? "Connected" : "Not connected") + (dev.battery !== null && dev.battery !== undefined ? "  ·  " + dev.battery + "%" : "")
            onActivated: App.ask(dev.name, "", [{text: dev.connected ? "Disconnect" : "Connect", go: dev.connected ? "Disconnect" : "Connect"}, {text: "Forget this device", go: "Remove", danger: true}, {text: "Cancel"}],
                                 (i, o) => { if (o && o.go) App.bluetooth.call(o.go, [dev.id], App.report) })
        }
    }
}
