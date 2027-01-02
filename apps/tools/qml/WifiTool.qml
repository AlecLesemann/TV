import QtQuick
import TV.UI
import "logic.js" as Logic

ListTool {
    id: page
    title: "Guest Wi-Fi"
    subtitle: net.length ? "Point a phone's camera at the code to join." : "Shows a code that visitors scan to join your Wi-Fi."
    readonly property var net: App.value("guest_wifi") || []
    function ask() {
        App.edit("Name of the Wi-Fi", net[0] || "", {minLength: 1, maxLength: 32, done: "Next"}, name => App.edit("Its password", "", {hint: "Leave it empty for a network without one", maxLength: 63, done: "Show the code"}, pass => {
            if (pass && pass.length < 8) App.ask("Wi-Fi passwords have at least 8 characters", "", ["OK"]); else App.set("guest_wifi", [name, pass]) }))
    }
    Item {
        visible: page.net.length > 0
        width: parent.width; height: 520
        Qr { id: code; x: 28; y: 20; width: 460; text: page.net.length ? Logic.wifi(page.net[0], page.net[1]) : "" }
        Column {
            anchors { left: code.right; leftMargin: 64; verticalCenter: code.verticalCenter }
            spacing: 8
            TvText { text: "Network"; muted: true } TvText { text: page.net[0] || ""; kind: "title" }
            Item { width: 1; height: 24 }
            TvText { text: page.net[1] ? "Password" : ""; muted: true } TvText { text: page.net[1] || ""; kind: "title"; font.family: "Courier Prime" }
        }
    }
    Line { icon: "pencil-simple"; title: page.net.length ? "Another network" : "Enter the Wi-Fi"; description: "Use your router's guest network if it has one. The TV keeps the password and shows it here to anyone."; onActivated: page.ask() }
    Line { visible: page.net.length > 0; icon: "trash"; kind: "plain"; title: "Forget it"; onActivated: App.set("guest_wifi", []) }
}
