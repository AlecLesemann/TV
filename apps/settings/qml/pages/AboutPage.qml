import QtQuick
import TV.UI
import TV.SettingsApp

SettingsPage {
    id: page
    title: "About"
    property var info: ({})
    function load() { App.system.json("Info", [], (i, e) => { if (!e) info = i }) }
    function time(s) { return s < 3600 ? Math.floor(s / 60) + " minutes" : s < 86400 ? Math.floor(s / 3600) + " hours" : Math.floor(s / 86400) + " days" }
    Component.onCompleted: load()
    Connections { target: App.system; function onAvailableChanged() { page.load() } }
    Line { kind: "info"; icon: "television"; title: "SmartTV OS"; value: page.info.version ? "Version " + page.info.version : "" }
    Line { kind: "info"; icon: "desktop-tower"; title: "Computer"; value: page.info.model || "Unknown" }
    Line { kind: "info"; icon: "cpu"; title: "Processor"; value: page.info.cpu || "" }
    Line { kind: "info"; icon: "graphics-card"; title: "Graphics"; value: page.info.graphics || "" }
    Line { kind: "info"; icon: "memory"; title: "Memory"; value: page.info.memory ? Math.round(page.info.memory / 1073741824) + " GB" : "" }
    Line { kind: "info"; icon: "clock"; title: "On for"; value: page.info.uptime ? page.time(page.info.uptime) : "" }
    Heading { text: "Reset" }
    Line {
        icon: "arrow-counter-clockwise"
        danger: true
        kind: "plain"
        title: "Erase everything and start over"
        description: "Deletes all profiles, sign-ins, apps and settings on this TV."
        onActivated: App.askAdult(() => App.ask("Erase everything?", "This can't be undone. The TV restarts and starts like new. USB drives are not touched.", [{text: "Cancel"}, {text: "Erase and restart", go: true, danger: true}],
                                                (i, o) => { if (o && o.go) App.system.call("FactoryReset", ["erase"], App.report) }))
    }
}
