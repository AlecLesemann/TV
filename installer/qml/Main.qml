import QtQuick
import TV.System
import TV.UI

TvWindow {
    id: win
    property var disks: []
    property var disk: null
    property int percent: 0
    property string message
    property string step: "welcome"     // welcome, disks, progress, done, failed

    function size(bytes) { return bytes >= 1e12 ? (bytes / 1e12).toFixed(1) + " TB" : Math.round(bytes / 1e9) + " GB" }
    function loadDisks() {
        installer.json("Disks", [], (list, error) => {
            disks = error ? [] : list.filter(d => !d.is_boot_medium)
            step = "disks"
        })
    }
    function start() {
        percent = 0; message = qsTr("Preparing the disk"); step = "progress"
        installer.call("Install", [disk.id, disk.id], (r, error) => { if (error) { message = error.message; step = "failed" } })
    }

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
        tint: ({welcome: "#7a4524", disks: "#24407a", progress: "#1f5a5e", done: "#7a4524", failed: "#6e2f45"})[win.step]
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
        TvButton { text: qsTr("Continue"); primary: true; focus: true; onActivated: win.loadDisks() }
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
        title: qsTr("Installing")
        text: qsTr("Keep the computer on. This usually takes a few minutes.")
        Column {
            width: parent.width; spacing: Theme.gap
            ProgressLine { width: parent.width; height: 12; value: win.percent / 100 }
            TvText { text: win.message + "  " + win.percent + "%"; color: Theme.textMuted }
        }
    }

    Step {
        name: "done"
        title: qsTr("Your TV is ready")
        text: qsTr("Remove the USB stick, then restart.")
        TvButton { text: qsTr("Restart"); primary: true; focus: true; onActivated: power.call("Restart", [], () => {}) }
    }

    Step {
        name: "failed"
        title: qsTr("Installation did not finish")
        text: win.message
        TvButton { text: qsTr("Try again"); primary: true; focus: true; onActivated: win.loadDisks() }
    }

    Dialog {
        id: confirm
        onChosen: (index) => { if (index === 1) win.start() }
    }
}
