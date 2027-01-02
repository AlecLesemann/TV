import QtQuick
import TV.System
import TV.UI

TvWindow {
    id: win
    property var disks: []
    property var disk: null
    property int percent: 0
    property string message
    property bool updating: false
    property var tv: null               // a disk with an older TV on it
    property string step: "welcome"     // welcome, found, disks, progress, done, failed

    function size(bytes) { return bytes >= 1e12 ? (bytes / 1e12).toFixed(1) + " TB" : Math.round(bytes / 1e9) + " GB" }
    readonly property string tryText: qsTr("It runs from the USB stick and changes nothing on this computer. Settings and sign-ins are forgotten when you turn it off. To install later, restart from the USB stick.")
    function loadDisks() {
        installer.json("Disks", [], (list, error) => {
            disks = error ? [] : list.filter(d => !d.is_boot_medium)
            step = "disks"
        })
    }
    function start() {
        updating = false; percent = 0; message = qsTr("Preparing the disk"); step = "progress"
        installer.call("Install", [disk.id, disk.id], (r, error) => { if (error) { message = error.message; step = "failed" } })
    }

    // Also while the welcome page is open: a disk may be connected later.
    function lookForTv() {
        installer.json("Disks", [], (list, error) => {
            if (error || step !== "welcome") return
            tv = list.find(d => !d.is_boot_medium && d.update_to) || null
            if (tv) step = "found"
        })
    }
    function update() {
        updating = true; percent = 0; message = qsTr("Checking the TV on this disk"); step = "progress"
        installer.call("Update", [tv.id], (r, error) => { if (error) { message = error.message; step = "failed" } })
    }
    Timer { running: win.step === "welcome"; interval: 2000; repeat: true; triggeredOnStart: true; onTriggered: win.lookForTv() }

    DBusService {
        id: installer
        service: "Installer1"
        onSignalReceived: (name, args) => {
            if (name !== "Progress") return
            if (args[0] < 0) { win.message = args[1]; win.step = "failed" }
            else if (args[0] >= 100) win.step = "done"
            else { win.percent = args[0]; win.message = args[1] }
        }
    }
    DBusService { id: power; service: "Power1" }

    Rectangle { anchors.fill: parent; anchors.margins: -400; color: Theme.bg }
    Backdrop {
        anchors.fill: parent
        anchors.margins: -200
        tint: ({welcome: "#7a4524", found: "#7a4524", disks: "#24407a", progress: "#1f5a5e", done: "#7a4524", failed: "#6e2f45"})[win.step]
    }

    component Step: FocusScope {
        id: self
        property string name
        property string title
        property string text
        default property alias content: body.data
        readonly property bool shown: win.step === name
        anchors.fill: parent
        enabled: shown; focus: shown; visible: shown || opacity > 0
        opacity: shown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        onShownChanged: if (shown) forceActiveFocus()
        Component.onCompleted: if (shown) forceActiveFocus()
        Column {
            x: Theme.marginX * 1.5; width: 1160
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.gapLarge
            Column {
                width: parent.width; spacing: Theme.gap
                TvText { text: self.title; kind: "display"; width: parent.width; wrapMode: Text.WordWrap }
                TvText { text: self.text; muted: true; width: 940; wrapMode: Text.WordWrap; lineHeight: 1.3; font.weight: Font.Medium; visible: text !== "" }
            }
            Item { id: body; width: parent.width; height: childrenRect.height }
        }
    }

    Step {
        name: "welcome"
        title: qsTr("Install SmartTV OS")
        text: qsTr("This turns the computer into a TV. Next, you choose the disk to install on. Everything on that disk will be erased.")
        Row {
            spacing: Theme.gap
            focus: true
            TvButton { id: continueButton; text: qsTr("Continue"); primary: true; focus: true; KeyNavigation.right: tryButton; onActivated: win.loadDisks() }
            TvButton { id: tryButton; text: qsTr("Try without installing"); KeyNavigation.left: continueButton; onActivated: tryIt.ask(qsTr("Try the TV first?"), win.tryText, [qsTr("Cancel"), qsTr("Try it")], 1) }
        }
    }

    Step {
        name: "found"
        title: qsTr("Update your TV")
        text: win.tv ? qsTr("This disk has SmartTV OS %1. Updating to %2 keeps your apps, sign-ins and settings.").arg(win.tv.installed_version).arg(win.tv.update_to) : ""
        Row {
            spacing: Theme.gap
            focus: true
            TvButton { id: updateButton; text: qsTr("Update"); primary: true; focus: true; KeyNavigation.right: eraseButton; onActivated: win.update() }
            TvButton { id: eraseButton; text: qsTr("Erase and install instead"); KeyNavigation.left: updateButton; KeyNavigation.right: tryNow; onActivated: win.loadDisks() }
            TvButton { id: tryNow; text: qsTr("Try without updating"); KeyNavigation.left: eraseButton; onActivated: tryIt.ask(qsTr("Try the TV first?"), win.tryText, [qsTr("Cancel"), qsTr("Try it")], 1) }
        }
    }

    Step {
        name: "disks"
        title: win.disks.length ? qsTr("Choose a disk") : qsTr("No disk found")
        text: win.disks.length ? qsTr("Everything on the disk you choose will be erased.")
                               : qsTr("SmartTV OS needs an internal disk of at least 16 GB. Check that it is connected.")
        Keys.onBackPressed: win.step = "welcome"
        Column {
            width: parent.width; spacing: Theme.gapSmall
            focus: true
            Repeater {
                id: list
                model: win.disks
                SettingRow {
                    required property var modelData
                    required property int index
                    width: parent.width
                    focus: index === 0
                    title: modelData.model + ", " + win.size(modelData.size)
                    description: modelData.contents === "Empty" ? qsTr("Empty disk") : qsTr("Contains: %1").arg(modelData.contents)
                    icon: "hard-drive"
                    KeyNavigation.up: index > 0 ? list.itemAt(index - 1) : null
                    KeyNavigation.down: index < list.count - 1 ? list.itemAt(index + 1) : null
                    onActivated: { win.disk = modelData; confirm.ask(qsTr("Erase this disk?"),
                        qsTr("%1 (%2) will be erased completely. This cannot be undone.").arg(modelData.model).arg(win.size(modelData.size)),
                        [qsTr("Cancel"), qsTr("Erase and install")], 0) }
                }
            }
            TvButton { text: qsTr("Look again"); visible: !win.disks.length; focus: visible; onActivated: win.loadDisks() }
        }
    }

    Step {
        name: "progress"
        title: win.updating ? qsTr("Updating") : qsTr("Installing")
        text: qsTr("Keep the computer on. This usually takes a few minutes.")
        Column {
            width: parent.width; spacing: Theme.gap
            ProgressLine { width: parent.width; height: 12; value: win.percent / 100 }
            TvText { text: win.message + "  " + win.percent + "%"; color: Theme.textMuted }
        }
    }

    Step {
        name: "done"
        title: win.updating ? qsTr("Your TV is updated") : qsTr("Your TV is ready")
        text: win.updating ? qsTr("Turn off, remove the USB stick, then turn the TV on again.") : qsTr("Remove the USB stick, then restart.")
        TvButton { text: win.updating ? qsTr("Turn off") : qsTr("Restart"); primary: true; focus: true; onActivated: power.call(win.updating ? "PowerOff" : "Restart", [], () => {}) }
    }

    Step {
        name: "failed"
        title: win.updating ? qsTr("The update did not finish") : qsTr("Installation did not finish")
        text: win.message
        TvButton { text: qsTr("Try again"); primary: true; focus: true; onActivated: { if (win.updating) win.step = "welcome"; else win.loadDisks() } }
    }

    Dialog {
        id: tryIt
        onChosen: (index) => { if (index === 1) Qt.exit(42) }   // see tvos-installer.service
    }
    Dialog {
        id: confirm
        onChosen: (index) => { if (index === 1) win.start() }
    }
}
