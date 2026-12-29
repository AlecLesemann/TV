import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    title: "System update"
    property var status: ({state: "idle"})
    readonly property string state_: status.state || "idle"
    busy: state_ === "checking" || state_ === "downloading"
    function load() { App.update.json("Status", [], (s, e) => { if (!e) status = s }) }
    Component.onCompleted: load()
    Connections {
        target: App.update
        function onAvailableChanged() { page.load() }
        function onSignalReceived(name, args) { if (name === "StatusChanged") page.status = JSON.parse(args[0]) }
    }
    Line {
        kind: "info"
        icon: page.state_ === "failed" ? "warning" : page.state_ === "ready" ? "check-circle" : "arrows-clockwise"
        title: ({checking: "Looking for an update…", downloading: "Downloading version " + (page.status.available || ""), ready: "Version " + (page.status.available || "") + " is ready", failed: "The update didn't work"})[page.state_]
               || (page.status.available ? "Version " + page.status.available + " is available" : "Up to date")
        description: page.state_ === "failed" ? page.status.error || "" : page.status.current ? "Installed: version " + page.status.current : App.update.available ? "" : "The update service is not running."
        value: page.state_ === "downloading" ? (page.status.percent || 0) + "%" : ""
    }
    Line {
        visible: page.state_ === "ready"
        icon: "arrow-clockwise"
        title: "Restart now to finish"
        kind: "plain"
        onActivated: App.power.call("Restart", [], App.report)
    }
    Line {
        visible: page.state_ !== "ready" && !!page.status.available
        enabled: !page.busy
        icon: "download-simple"
        title: "Download and install"
        kind: "plain"
        onActivated: App.update.call("Apply", [], App.report)
    }
    Line {
        visible: page.state_ !== "ready"
        enabled: App.update.available && !page.busy
        icon: "magnifying-glass"
        title: "Check now"
        kind: "plain"
        onActivated: App.update.call("Check", [], App.report)
    }
    Line {
        icon: "moon-stars"
        kind: "toggle"
        title: "Update automatically"
        description: "Updates download in the background and start with the next restart. If a new version doesn't start, the TV goes back to the old one."
        checked: Settings.values["updates.automatic"] === true
        onToggled: next => Settings.set("updates.automatic", next)
    }
}
