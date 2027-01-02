import QtQuick
import TV.UI
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Phone remote"
    property var status: ({enabled: true, phones: []})
    function load() { App.remote.json("Status", [], (s, e) => { if (!e && s) { status = s; model.sync(s.phones, "id") } }) }
    Component.onCompleted: load()
    Connections {
        target: App.remote
        function onAvailableChanged() { page.load() }
        function onSignalReceived(name) { if (name === "Changed") page.load() }
    }
    SyncModel { id: model }
    Component { id: pairing; PairPage {} }

    Line {
        icon: "qr-code"
        title: "Connect a phone"
        description: "Use it as a remote and keyboard. There is nothing to install."
        enabled: App.remote.available
        onActivated: App.stack.push(pairing)
    }
    Line {
        visible: model.count > 0
        icon: "device-mobile"
        kind: "toggle"
        title: "Phones can control the TV"
        enabled: App.remote.available
        checked: page.status.enabled === true
        onToggled: next => App.remote.call("SetEnabled", [next], App.report)
    }
    Heading { text: model.count ? "Connected phones" : "" }
    Repeater {
        model: model
        Line {
            required property string entry
            readonly property var phone: JSON.parse(entry)
            icon: "device-mobile"
            title: phone.name
            value: "Since " + new Date(phone.added * 1000).toLocaleDateString(Qt.locale(), Locale.ShortFormat)
            onActivated: App.ask("Remove " + phone.name + "?", "It can't control the TV any more until it is connected again.", [{text: "Remove", go: true, danger: true}, {text: "Cancel"}],
                                 (i, o) => { if (o && o.go) App.remote.call("Forget", [phone.id], App.report) })
        }
    }
    Heading { note: true; text: "Works while the phone is on the same home network as the TV." }
}
