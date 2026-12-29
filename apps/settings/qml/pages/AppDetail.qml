import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    property string appId
    property var app: ({})
    property int percent: -2                // -2: nothing under way
    property string note: ""
    title: app.name || ""
    subtitle: app.description || ""
    busy: percent >= 0

    function load() { App.apps.json("Get", [appId], (a, e) => { if (!e) app = a }) }
    function change(method) {
        const go = () => { percent = 0; note = ""; App.apps.call(method, [appId], (r, e) => { if (e) { percent = -2; App.report(r, e) } }) }
        if (method === "Install" && Settings.values["parental.require_pin_for_install"] === true) App.askAdult(go)
        else go()
    }
    Component.onCompleted: load()
    Connections {
        target: App.apps
        function onSignalReceived(name, args) {
            if (name === "AppsChanged" || name === "StateChanged") page.load()
            if (name === "InstallProgress" && args[0] === page.appId) {
                page.percent = args[1] < 0 || args[1] >= 100 ? -2 : args[1]
                page.note = args[1] < 0 ? args[2] || "It didn't work. Check the internet connection and try again." : args[1] >= 100 ? "" : args[2]
            }
        }
    }
    Heading { note: true; text: page.note }
    Line {
        visible: page.app.installed === true
        icon: "play"
        title: "Open"
        onActivated: App.apps.call("Launch", [page.appId, "{}"], App.report)
    }
    Line {
        visible: page.app.installed === false
        icon: "download-simple"
        title: page.percent >= 0 ? "Installing" : "Install"
        value: page.percent >= 0 ? page.percent + "%" : ""
        enabled: page.percent < 0
        onActivated: page.change("Install")
    }
    Line {
        visible: page.app.installed === true && page.app.update_available === true
        icon: "arrow-circle-up"
        title: "Update"
        value: page.percent >= 0 ? page.percent + "%" : ""
        enabled: page.percent < 0
        onActivated: page.change("Update")
    }
    Line {
        visible: page.app.state === "running" && page.appId !== "settings"
        icon: "x-circle"
        title: "Close"
        description: "Helps when an app has stopped responding."
        kind: "plain"
        onActivated: App.apps.call("Close", [page.appId], App.report)
    }
    Line {
        visible: page.app.installed === true && page.app.removable !== false
        icon: "trash"
        danger: true
        kind: "plain"
        title: "Remove"
        onActivated: App.ask("Remove " + page.app.name + "?", "Its sign-in and data on this TV are deleted too.", [{text: "Remove", go: true, danger: true}, {text: "Cancel"}],
                             (i, o) => { if (o && o.go) App.apps.call("Uninstall", [page.appId], App.report) })
    }
    Heading { text: page.app.subscription || (page.app.limitations || []).length ? "Good to know" : "" }
    Heading { note: true; text: page.app.subscription ? "Needs its own subscription or account." : "" }
    Repeater { model: page.app.limitations || []; Heading { required property string modelData; note: true; text: modelData } }
}
