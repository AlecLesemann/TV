import QtQuick
import TV.UI
import TV.Spotify

FocusScope {
    id: root
    required property var app
    readonly property int days: Spot.account.since ? Math.max(0, Math.round(182 - (Date.now() - Spot.account.since) / 86400000)) : 0
    Backdrop { anchors.fill: parent; tint: "#1f5a3a"; dimming: 0.5 }
    Row {
        x: Theme.marginX; y: Theme.marginY + 20
        spacing: 28
        RoundedImage { width: 96; height: 96; radius: 8; visible: !!Spot.account.image; source: Spot.account.image || "" }
        Column {
            anchors.verticalCenter: parent.verticalCenter
            TvText { kind: "title"; text: Spot.account.name || "Your account" }
            TvText { muted: true; text: "Signed in to Spotify on this TV" + (root.days ? ". Spotify asks again in about " + root.days + " days." : "") }
        }
    }
    TvList {
        x: Theme.marginX; y: 240
        width: 1200; height: contentHeight
        focus: true
        spacing: 12
        model: [
            {icon: "devices", title: "Connect the player to another account", text: "This TV appears as “" + Player.device + "” in the Spotify app. Choose it there with the other account.", run: () => sure.ask("Disconnect the player?", "The music stops until you choose this TV in the Spotify app again.", [{text: "Disconnect", danger: true, run: () => Player.unpair()}, {text: "Cancel", run: () => {}}], 1)},
            {icon: "sign-out", title: "Sign out", text: "Removes this account and the player's sign-in from this TV.", run: () => sure.ask("Sign out of Spotify?", "", [{text: "Sign out", danger: true, run: () => { Player.soloist.forget(); Spot.signOut() }}, {text: "Cancel", run: () => {}}], 1)},
            {icon: "key", title: "Change the keys", text: "For a new Client ID or Soloist key. This also signs you out.", run: () => sure.ask("Remove the keys?", "You will need to enter them again.", [{text: "Remove", danger: true, run: () => { Player.soloist.forget(); Spot.forgetKeys() }}, {text: "Cancel", run: () => {}}], 1)}
        ]
        delegate: SettingRow {
            required property var modelData
            icon: modelData.icon; title: modelData.title; description: modelData.text
            onActivated: modelData.run()
        }
    }
    Dialog { id: sure; onChosen: (i, o) => o.run() }
}
