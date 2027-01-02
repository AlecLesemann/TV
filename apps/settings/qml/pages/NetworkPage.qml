import QtQuick
import TV.UI
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Network"
    Component.onDestruction: speed.stop()
    SpeedTest { id: speed; Component.onCompleted: { const a = Qt.application.arguments.find(x => x.startsWith("--speed-url=")); if (a) address = a.slice(12) } }
    property var status: ({state: "offline", kind: "none"})
    property string joining: ""
    property string problem: ""
    readonly property bool wifi: status.wifi_available === true
    busy: joining !== ""

    function loadStatus() { App.network.json("Status", [], (s, e) => { if (!e) took(s) }) }
    function loadNetworks() { App.network.json("Networks", [], (n, e) => { if (!e) networks.sync(n, "ssid") }) }
    function took(s) {
        status = s
        if (s.kind === "wifi" && s.ssid === joining) joining = ""
        if (!s.wifi_available || !s.wifi_enabled) networks.sync([], "ssid")
    }
    function join(ssid, password) { joining = ssid; problem = ""; App.network.call("Connect", [ssid, password], (r, e) => { if (e) { joining = ""; App.report(r, e) } }) }
    function pick(n) {
        if (n.active || n.saved) {
            App.ask(n.ssid, n.active ? "Connected" : "Saved on this TV", (n.active ? [] : [{text: "Connect", go: "join"}]).concat([{text: "Forget this network", go: "forget", danger: true}, {text: "Cancel"}]), (i, o) => {
                if (!o) return
                if (o.go === "join") page.join(n.ssid, "")
                if (o.go === "forget") App.network.call("Forget", [n.ssid], App.report)
            })
        } else if (n.supported === false) App.ask(n.ssid, "This TV can't join this kind of network. It needs one with an ordinary password.", ["OK"])
        else if (n.secure) App.edit("Password for " + n.ssid, "", {password: true, minLength: 8, maxLength: 64, done: "Connect"}, text => page.join(n.ssid, text))
        else join(n.ssid, "")
    }
    Component.onCompleted: { loadStatus(); loadNetworks(); App.network.call("Scan") }
    Timer { interval: 12000; repeat: true; running: page.wifi && page.activeFocus; onTriggered: App.network.call("Scan") }
    Connections {
        target: App.network
        function onAvailableChanged() { page.loadStatus(); page.loadNetworks() }
        function onSignalReceived(name, args) {
            if (name === "StatusChanged") page.took(JSON.parse(args[0]))
            else if (name === "NetworksChanged") page.loadNetworks()
            else if (name === "ConnectFailed") { page.joining = ""; page.problem = args[0] + ": " + args[1] }
        }
    }
    SyncModel { id: networks }

    Line {
        icon: page.status.state === "online" ? "globe" : page.status.state === "limited" ? "globe-x" : "wifi-slash"
        kind: "info"
        title: page.status.state === "online" ? "Connected to the internet" : page.status.state === "limited" ? "Connected, but the internet can't be reached" : "Not connected"
        description: [page.status.kind === "wifi" ? "Wi-Fi: " + page.status.ssid : page.status.kind === "ethernet" ? "Network cable" : "", page.status.address ? "Address " + page.status.address : ""].filter(x => x).join("  ·  ")
    }
    Heading { note: true; text: page.problem }
    Line {
        visible: page.wifi
        icon: "wifi-high"
        kind: "toggle"
        title: "Wi-Fi"
        checked: page.status.wifi_enabled === true
        onToggled: next => App.network.call("SetWifiEnabled", [next], App.report)
    }
    Heading { note: true; text: page.wifi ? "" : "No Wi-Fi adapter found. Plug in a network cable, or a USB Wi-Fi adapter to use Wi-Fi." }
    Heading { text: networks.count ? "Networks nearby" : page.wifi && page.status.wifi_enabled ? "Looking for networks…" : "" }
    Repeater {
        model: networks
        Line {
            required property string entry
            readonly property var net: JSON.parse(entry)
            icon: net.strength > 66 ? "wifi-high" : net.strength > 33 ? "wifi-medium" : "wifi-low"
            title: net.ssid
            description: page.joining === net.ssid ? "Connecting…" : net.active ? "Connected" : net.saved ? "Saved" : net.secure ? "" : "Open: anyone nearby can use it"
            busy: page.joining === net.ssid
            value: net.secure && !net.saved ? "Password" : ""
            onActivated: page.pick(net)
        }
    }
    Heading { text: "Speed" }
    Line {
        icon: "gauge"
        kind: "plain"
        title: speed.running ? "Measuring…" : "Test the speed"
        description: speed.failed ? "That didn't work. Check the connection and try again."
                   : speed.megabits > 0 && !speed.running ? (speed.megabits >= 40 ? "Enough for 4K." : speed.megabits >= 10 ? "Enough for 1080p." : speed.megabits >= 4 ? "Enough for 720p." : "Too slow for good video.") + " Measured with GitHub, where the TV gets its updates."
                   : "How fast this TV can download. Takes about 10 seconds and up to several hundred megabytes."
        value: speed.megabits > 0 ? (speed.megabits < 10 ? speed.megabits.toFixed(1) : Math.round(speed.megabits)) + " Mbit/s" : ""
        onActivated: if (speed.running) speed.stop(); else App.system.json("Info", [], (i, e) => speed.start(e ? "" : i.version || ""))
        Rectangle { visible: speed.running; anchors { left: parent.left; bottom: parent.bottom; leftMargin: 24; bottomMargin: 6 } height: 4; radius: 2; width: (parent.width - 48) * speed.progress; color: Theme.accent }
    }
}
