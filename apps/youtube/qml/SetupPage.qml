import QtQuick
import TV.UI
import TV.YouTube

// Once per TV: the Google API client that lets this app ask YouTube for anything.
FocusScope {
    id: root
    signal leave()
    property string typedId
    Keys.onBackPressed: leave()

    SetupLink { id: link; active: true; onReceived: (id, secret) => Tube.setClient(id, secret) }
    Backdrop { anchors.fill: parent; tint: "#7a2430"; dimming: 0.3 }
    Column {
        anchors.centerIn: parent
        width: 1240
        spacing: 28
        TvText { kind: "title"; text: "Connect this TV to YouTube" }
        TvText { width: parent.width; wrapMode: Text.WordWrap; muted: true; lineHeight: 1.3
            text: "YouTube gives each app its own key. You make yours once, for free, at console.cloud.google.com:\n"
                + "1.  Create a project and turn on “YouTube Data API v3”.\n"
                + "2.  Set up the consent screen. If it offers to publish the app, do: otherwise the sign-in ends after 7 days.\n"
                + "3.  Create an OAuth client of type “TVs and Limited Input devices” and download its file." }
        TvText { visible: link.address !== ""; muted: true; text: "Then, on a phone or computer on the same network, open" }
        TvText { visible: link.address !== ""; kind: "heading"; color: Theme.accent; text: link.address }
        TvText { visible: link.address === ""; muted: true; text: "This TV is not connected to a network that a phone could reach." }
        TvButton { focus: true; icon: "keyboard"; text: "Type it here instead"; onActivated: entry.edit("Client ID", "", {hint: "Ends in .apps.googleusercontent.com", done: "Next", minLength: 10}) }
    }
    TextEntry {
        id: entry
        onAccepted: text => {
            if (!root.typedId) { root.typedId = text.trim(); edit("Client secret", "", {done: "Save", minLength: 6}) }
            else Tube.setClient(root.typedId, text.trim())
        }
        onDismissed: root.typedId = ""
    }
}
