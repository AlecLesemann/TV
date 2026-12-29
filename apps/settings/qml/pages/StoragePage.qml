import QtQuick
import TV.UI
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Storage"
    property var usage: null
    property bool clearing: false
    busy: usage === null || clearing
    function load() { App.storage.json("Usage", [], (u, e) => { if (!e) usage = u }) }
    function loadDrives() { App.storage.json("Drives", [], (d, e) => { if (!e) drives.sync(d, "id") }) }
    Component.onCompleted: { load(); loadDrives() }
    Connections {
        target: App.storage
        function onAvailableChanged() { page.load(); page.loadDrives() }
        function onSignalReceived() { page.loadDrives() }
    }
    KeyedModel { id: drives }

    Item {
        width: parent.width
        height: 150
        visible: page.usage !== null
        TvText { x: 28; text: page.usage ? App.bytes(page.usage.free) + " free of " + App.bytes(page.usage.total) : ""; kind: "heading" }
        Rectangle {
            id: bar
            x: 28; y: 64
            width: parent.width - 56
            height: 20
            radius: 10
            color: Theme.surfaceStrong
            clip: true
            Row {
                Repeater {
                    model: page.usage ? [[page.usage.apps, Theme.accent], [page.usage.cache, "#7aa7ff"], [page.usage.other, Theme.textDim]] : []
                    Rectangle { required property var modelData; height: 20; width: bar.width * modelData[0] / Math.max(1, page.usage.total); color: modelData[1] }
                }
            }
        }
        Row {
            x: 28; y: 100
            spacing: 40
            Repeater {
                model: page.usage ? [["Apps", page.usage.apps, Theme.accent], ["Temporary files", page.usage.cache, "#7aa7ff"], ["Other", page.usage.other, Theme.textDim]] : []
                Row {
                    required property var modelData
                    spacing: 12
                    Rectangle { width: 18; height: 18; radius: 9; color: parent.modelData[2]; anchors.verticalCenter: parent.verticalCenter }
                    TvText { text: parent.modelData[0] + "  " + App.bytes(parent.modelData[1]); kind: "caption"; muted: true }
                }
            }
        }
    }
    Line {
        icon: "broom"
        kind: "plain"
        title: "Clear temporary files"
        description: "Apps may start a little slower the next time. You stay signed in."
        value: page.usage ? App.bytes(page.usage.cache) : ""
        busy: page.clearing
        onActivated: {
            if (page.clearing) return
            page.clearing = true
            App.storage.call("ClearCache", [], (freed, e) => { page.clearing = false; page.load(); if (e) App.report(freed, e); else App.toast(App.bytes(Number(freed)) + " freed", "broom") })
        }
    }
    Line { icon: "squares-four"; title: "Manage apps"; onActivated: App.stack.push(apps); Component { id: apps; AppsPage {} } }
    Heading { text: "USB drives" }
    Heading { note: true; text: drives.count ? "" : "None connected. Plug one in to play its films, music and photos." }
    Repeater {
        model: drives
        Line {
            required property string entry
            readonly property var drive: JSON.parse(entry)
            icon: "usb"
            kind: "plain"
            title: drive.name
            description: drive.mounted ? "Select to remove safely" : "Safe to unplug"
            value: (drive.free !== null ? App.bytes(drive.free) + " free of " : "") + App.bytes(drive.size)
            onActivated: if (drive.mounted) App.storage.call("Eject", [drive.id], (r, e) => { if (e) App.report(r, e); else App.toast(drive.name + " can be unplugged", "usb") })
        }
    }
}
