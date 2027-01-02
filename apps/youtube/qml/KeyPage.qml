import QtQuick
import TV.UI
import TV.YouTube

// A Google API key, which YouTube wants for reading comments. Given as the client was: on a phone, or typed here.
FocusScope {
    id: root
    signal done()
    property string problem
    readonly property bool hidden: link.address.startsWith("http://10.0.2.15:")
    function save(key) { if (Tube.setKey(key)) done(); else problem = "That does not look like an API key. It usually begins with AIza." }

    SetupLink { id: link; keyOnly: true; active: true; onReceived: (id, secret, key) => root.save(key) }
    Ground { anchors.fill: parent; tint: "#7a2430"; dimming: 0.3 }
    Column {
        anchors.centerIn: parent
        width: 1240
        spacing: 28
        TvText { kind: "title"; text: "Comments need an API key" }
        TvText { width: parent.width; wrapMode: Text.WordWrap; muted: true; lineHeight: 1.3
            text: "It is free and belongs to the Google Cloud project you already have:\n"
                + "1.  Open console.cloud.google.com/apis/credentials on a phone or computer.\n"
                + "2.  Choose “Create credentials”, then “API key”, and restrict it to “YouTube Data API v3”." }
        TvText { visible: link.address !== ""; width: parent.width; wrapMode: Text.WordWrap; muted: true; text: root.hidden ? "Then, on this computer only, open" : "Then, on the same network as this TV, open" }
        TvText { visible: link.address !== ""; kind: "heading"; color: Theme.accent; text: link.address.replace("10.0.2.15", "localhost") }
        TvText { visible: text !== ""; width: parent.width; wrapMode: Text.WordWrap; color: Theme.danger; text: root.problem }
        TvButton { focus: true; icon: "keyboard"; text: "Type it here instead"; onActivated: entry.edit("API key", "", {hint: "Usually begins with AIza", done: "Save", minLength: 30}) }
    }
    TextEntry { id: entry; onAccepted: text => root.save(text) }
}
