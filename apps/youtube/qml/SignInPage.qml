import QtQuick
import TV.UI

// Google's sign-in for TVs: a short code, typed on a phone or computer.
FocusScope {
    id: root
    signal leave()
    Component.onCompleted: Tube.startSignIn()
    Component.onDestruction: Tube.cancelSignIn()
    Keys.onBackPressed: leave()

    Ground { anchors.fill: parent; tint: "#7a2430"; dimming: 0.3 }
    Column {
        anchors.centerIn: parent
        width: 1100
        spacing: 32
        TvText { anchors.horizontalCenter: parent.horizontalCenter; kind: "title"; text: "Sign in to YouTube" }
        TvText { width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WordWrap; muted: true; text: Tube.signInProblem || "On your phone or computer, go to" }
        Spinner { anchors.horizontalCenter: parent.horizontalCenter; visible: !Tube.pending && !Tube.signInProblem }
        TvText { anchors.horizontalCenter: parent.horizontalCenter; visible: !!Tube.pending; kind: "heading"; color: Theme.accent; text: Tube.pending ? Tube.pending.url.replace(/^https?:\/\/(www\.)?/, "") : "" }
        TvText { anchors.horizontalCenter: parent.horizontalCenter; visible: !!Tube.pending; muted: true; text: "and enter this code" }
        TvText { anchors.horizontalCenter: parent.horizontalCenter; visible: !!Tube.pending; kind: "display"; text: Tube.pending ? Tube.pending.code : ""; Accessible.name: text }
        TvText { width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WordWrap; visible: !!Tube.pending; kind: "caption"; dim: true; text: "This lets the TV see your subscriptions, playlists and liked videos. It can also like videos for you, and changes nothing else. If your Google Cloud project is for personal use, sign in with the account that made it." }
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 20
            TvButton { id: again; focus: true; text: Tube.signInProblem ? "Try again" : "New code"; onActivated: Tube.startSignIn(); Keys.onRightPressed: change.forceActiveFocus() }
            TvButton { id: change; text: "Change the API client"; onActivated: Tube.forgetClient(); Keys.onLeftPressed: again.forceActiveFocus() }
        }
    }
}
