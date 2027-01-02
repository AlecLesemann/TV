import QtQuick
import TV.UI

// Signing in with a code at plex.tv/link.
Item {
    id: root
    anchors.fill: parent
    signal connected()
    function start() {
        wait.open()
        Library.service.json("BeginLink", ["plex", ""], (l, e) => {
            wait.close()
            if (e) { said.ask("No code available", e.message, ["OK"]); return }
            code.link = l.link; code.text = l.code
            code.open()
        })
    }
    Connections {
        target: Library
        function onLinked(link, state, detail) {
            if (link !== code.link || !code.opened) return
            code.close()
            Library.loadSources()
            if (state === "done") root.connected()
            else if (state === "expired") said.ask("The code has expired", "Ask for a new one and try again.", again)
            else if (/no media server/.test(detail)) said.ask("This account has no server yet", "The sign-in worked. Now install Plex Media Server on the computer with your films and sign in there with the same account. Then connect again.", again)
            else said.ask("Your server can't be reached", "The sign-in worked, but the computer with Plex Media Server does not answer. Check that it is on and in the same network as this TV.", again)
        }
    }
    readonly property var again: [{text: "Try again", icon: "arrow-clockwise", run: () => root.start()}, {text: "Close", run: () => {}}]
    Dialog { id: said; onChosen: (i, o) => { if (o.run) o.run() } }
    Modal { id: wait; dismissable: false; Spinner { anchors.centerIn: parent; size: 96 } }
    Modal {
        id: code
        property string link
        property string text
        scrim: "#f2080a11"
        Column {
            anchors.centerIn: parent
            width: 1100
            spacing: 40
            TvText { width: parent.width; kind: "heading"; text: "On your phone or computer, go to"; horizontalAlignment: Text.AlignHCenter }
            TvText { width: parent.width; kind: "title"; text: "plex.tv/link"; color: Theme.accent; horizontalAlignment: Text.AlignHCenter }
            TvText { width: parent.width; kind: "heading"; text: "Sign in and type this code"; horizontalAlignment: Text.AlignHCenter }
            TvText { anchors.horizontalCenter: parent.horizontalCenter; text: code.text; font.pixelSize: 150; font.weight: Font.ExtraBold; font.letterSpacing: 18; elide: Text.ElideNone }
            Row { anchors.horizontalCenter: parent.horizontalCenter; spacing: 20; Spinner { size: 36 } TvText { muted: true; text: "Waiting for you to type it. Press Back to cancel." } }
        }
    }
}
