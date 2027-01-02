import QtQuick
import TV.UI
import TV.Spotify

// The keys and the sign-in are entered on a phone or computer: see setup/setup.html.
FocusScope {
    id: root
    property string address
    signal leave()
    // VirtualBox's NAT gives every virtual machine this address, which nothing outside can reach.
    readonly property bool hidden: address.startsWith("http://10.0.2.15:")
    Keys.onBackPressed: leave()

    Backdrop { anchors.fill: parent; tint: "#1f5a3a"; dimming: 0.3 }
    Column {
        anchors.centerIn: parent
        width: 1240
        spacing: 30
        Row { spacing: 20; Icon { name: "spotify-logo"; size: 64; filled: true; color: Theme.text; anchors.verticalCenter: parent.verticalCenter } TvText { kind: "title"; text: Spot.hasKeys ? "Sign in to Spotify" : Spot.keys.client ? "Change the player key" : "Connect this TV to Spotify" } }
        TvText { width: parent.width; wrapMode: Text.WordWrap; muted: true; lineHeight: 1.3
            text: Spot.hasKeys ? "Spotify asks for this once, and again every 6 months." : Spot.keys.client ? "Open the page below and paste the key from Spotify's Soloist page. Your sign-in stays." : "You need Spotify Premium and two free keys of your own. The page below explains each step, and takes a few minutes." }
        TvText { visible: root.address !== "" && !root.hidden; muted: true; text: "On a computer or phone on the same network as this TV, open" }
        TvText { visible: root.address !== "" && !root.hidden; kind: "title"; color: Theme.accent; text: root.address }
        TvText { visible: root.address !== "" && !root.hidden && (Spot.hasKeys || !Spot.keys.client); kind: "caption"; dim: true; text: "A computer is easiest, because you have to copy an address at the end." }
        TvText { visible: root.address === ""; muted: true; text: "Connect this TV to your network to continue. The address to open then appears here." }
        TvText { visible: root.hidden; width: parent.width; wrapMode: Text.WordWrap; muted: true; lineHeight: 1.3
            text: "This virtual machine is hidden from your network. In VirtualBox, set Settings > Network to “Bridged Adapter”, and this TV's own address appears here." }
        TvText { visible: text !== ""; width: parent.width; wrapMode: Text.WordWrap; color: Theme.danger; text: Spot.signInProblem }
        TvButton { focus: true; icon: "arrow-left"; text: "Not now"; onActivated: root.leave() }
    }
}
