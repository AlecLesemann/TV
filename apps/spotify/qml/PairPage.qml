import QtQuick
import TV.UI
import TV.Spotify

// Spotify's player gets its own sign-in from the Spotify app on a phone or computer, once.
FocusScope {
    id: root
    signal leave()
    Keys.onBackPressed: leave()
    readonly property bool waiting: Player.known && !Player.paired && !Player.problem

    Backdrop { anchors.fill: parent; tint: "#1f5a3a"; dimming: 0.3 }
    Column {
        anchors.centerIn: parent
        width: 1240
        spacing: 30
        TvText { kind: "title"; text: Player.problem ? "Spotify's player is not ready" : root.waiting ? "One last step" : Player.installing >= 0 ? "Getting Spotify's player" : "Starting Spotify" }
        TvText { visible: !!Player.problem; width: parent.width; wrapMode: Text.WordWrap; muted: true; text: Player.problem }
        TvText { visible: root.waiting; width: parent.width; wrapMode: Text.WordWrap; muted: true; lineHeight: 1.4
            text: "1.  Open the Spotify app on a phone or computer on the same network as this TV.\n2.  Play any song and tap the devices button next to it.\n3.  Choose" }
        TvText { visible: root.waiting; kind: "title"; color: Theme.accent; text: Player.device }
        TvText { visible: root.waiting; width: parent.width; wrapMode: Text.WordWrap; kind: "caption"; dim: true; text: "If it is not in the list, check that the phone uses the same network and not a guest network or a VPN. Use the account you signed in with here." }
        ProgressLine { visible: Player.installing >= 0 && !Player.problem; width: 700; value: Player.installing / 100 }
        Spinner { visible: !Player.problem && Player.installing < 0 }
        Row {
            spacing: 20
            TvButton { id: again; visible: !!Player.problem; text: "Try again"; primary: !Player.refused; onActivated: { Player.start(); back.forceActiveFocus() } Keys.onRightPressed: keys.forceActiveFocus() }
            TvButton { id: keys; visible: !!Player.problem; text: Player.refused ? "Change the player key" : "Change the keys"; primary: Player.refused; onActivated: if (Player.refused) Spot.forgetPlayerKey(); else Spot.forgetKeys(); Keys.onLeftPressed: again.forceActiveFocus(); Keys.onRightPressed: back.forceActiveFocus() }
            TvButton { id: back; focus: true; icon: "arrow-left"; text: "Not now"; onActivated: root.leave(); Keys.onLeftPressed: if (keys.visible) keys.forceActiveFocus(); Keys.onRightPressed: if (change.visible) change.forceActiveFocus() }
            TvButton { id: change; visible: !Player.problem && root.waiting; text: "Change the player key"; onActivated: Spot.forgetPlayerKey(); Keys.onLeftPressed: back.forceActiveFocus() }
        }
    }
    Connections { target: Player; function onProblemChanged() { if (Player.problem) (Player.refused ? keys : again).forceActiveFocus() } }
}
