import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Apps"
    property var list: []
    property bool failed: false
    function load() {
        App.apps.json("List", [], (l, e) => {
            failed = !!e
            if (e) return
            list = l.filter(a => !a.hidden)
            const byName = (a, b) => a.name.localeCompare(b.name)
            installed.sync(list.filter(a => a.installed).sort(byName), "id")
            available.sync(list.filter(a => !a.installed).sort(byName), "id")
        })
    }
    Component.onCompleted: load()
    Connections {
        target: App.apps
        function onAvailableChanged() { page.load() }
        function onSignalReceived(name) { if (name === "AppsChanged" || name === "StateChanged") page.load() }
    }
    KeyedModel { id: installed }
    KeyedModel { id: available }
    Component { id: detail; AppDetail {} }

    Heading { note: true; text: page.failed && !App.apps.available ? "The app service is not running. It restarts by itself in a moment." : "" }
    Line {
        visible: page.list.some(a => a.update_available)
        icon: "download-simple"
        title: "Update all"
        value: page.list.filter(a => a.update_available).length + " waiting"
        onActivated: App.apps.call("Update", [""], App.report)
    }
    Heading { text: installed.count ? "Installed" : "" }
    Repeater {
        model: installed
        Line {
            required property string entry
            readonly property var app: JSON.parse(entry)
            title: app.name
            icon: app.icon_path ? " " : "app-window"
            picture: app.icon_path || ""
            value: app.update_available ? "Update available" : app.state === "running" ? "Open" : ""
            onActivated: App.stack.push(detail, {appId: app.id, app: app})
        }
    }
    Heading { text: available.count ? "Available" : "" }
    Repeater {
        model: available
        Line {
            required property string entry
            readonly property var app: JSON.parse(entry)
            title: app.name
            icon: app.icon_path ? " " : "app-window"
            picture: app.icon_path || ""
            onActivated: App.stack.push(detail, {appId: app.id, app: app})
        }
    }
}
