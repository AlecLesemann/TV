import QtQuick
import TV.UI
import TV.YouTube

// Once per TV: the Google API client that lets this app ask YouTube for anything.
FocusScope {
    id: root
    signal leave()
    property string typedId
    property string problem
    // VirtualBox's NAT gives every virtual machine this address, which nothing outside can reach.
    readonly property bool hidden: link.address.startsWith("http://10.0.2.15:")
    function save(id, secret, key) { typedId = ""; if (Tube.setClient(id, secret, key) === false) problem = "Those values are not a Google client ID and secret. Please check them." }
    Keys.onBackPressed: leave()

    SetupLink { id: link; active: true; onReceived: (id, secret, key) => root.save(id, secret, key) }
    Ground { anchors.fill: parent; tint: "#7a2430"; dimming: 0.3 }
    Column {
        anchors.centerIn: parent
        width: 1240
        spacing: 28
        TvText { kind: "title"; text: "Connect this TV to YouTube" }
        TvText { width: parent.width; wrapMode: Text.WordWrap; muted: true; lineHeight: 1.3
            text: "YouTube gives each app its own key. You make yours once, for free, at console.cloud.google.com:\n"
                + "1.  Create a project and turn on “YouTube Data API v3”.\n"
                + "2.  Set up the consent screen. If it shows the status “Testing”, publish the app: otherwise the sign-in may end after 7 days.\n"
                + "3.  Create an OAuth client of type “TVs and Limited Input devices” and download its file." }
        TvText { visible: link.address !== "" && !root.hidden; muted: true; text: "Then, on a phone or computer on the same network as this TV, open" }
        TvText { visible: link.address !== "" && !root.hidden; kind: "heading"; color: Theme.accent; text: link.address }
        TvText { visible: link.address === ""; muted: true; text: "Connect this TV to your network to continue. The address to open then appears here." }
        TvText { visible: root.hidden; width: parent.width; wrapMode: Text.WordWrap; muted: true; lineHeight: 1.3
            text: "This virtual machine is hidden from your network. In VirtualBox, set Settings > Network to “Bridged Adapter”, and this TV's own address appears here.\nOr, on this computer only, open " + link.address.replace("10.0.2.15", "localhost") }
        TvText { visible: text !== ""; width: parent.width; wrapMode: Text.WordWrap; color: Theme.danger; text: root.problem }
        TvButton { focus: true; icon: "keyboard"; text: "Type it here instead"; onActivated: entry.edit("Client ID", "", {hint: "Ends in .apps.googleusercontent.com", done: "Next", minLength: 10}) }
    }
    TextEntry {
        id: entry
        onAccepted: text => {
            if (!root.typedId) { root.typedId = text.trim(); edit("Client secret", "", {done: "Save", minLength: 6}) }
            else root.save(root.typedId, text.trim())
        }
        onDismissed: root.typedId = ""
    }
}
