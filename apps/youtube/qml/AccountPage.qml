import QtQuick
import TV.UI

FocusScope {
    id: root
    required property var app
    Ground { anchors.fill: parent; tint: "#7a2430"; dimming: 0.5 }
    Row {
        id: who
        x: Theme.marginX; y: Theme.marginY + 20
        spacing: 28
        RoundedImage { width: 96; height: 96; radius: 48; source: Tube.account.image || "" }
        Column {
            anchors.verticalCenter: parent.verticalCenter
            TvText { kind: "title"; font.family: Look.font; text: Tube.account.name || "Your account" }
            TvText { muted: true; font.family: Look.font; text: "Signed in to YouTube on this TV" }
        }
    }
    FocusScope {
        x: Theme.marginX; y: 240
        width: 1200; height: list.height
        focus: true
        TvList {
            id: list
            width: parent.width
            height: contentHeight
            focus: true
            spacing: 12
            // Texts are functions, so that a change of one does not build the list again, which would move the focus.
            model: [
                {icon: "crown", title: "YouTube Premium: sign in to the player", text: () => "Videos play in Google Chrome, which needs its own sign-in to know about Premium. Do this once: you come back here afterwards.", run: () => root.app.signInToPlayer()},
                {icon: "paint-brush", title: "Look", text: () => Look.tv ? "Like YouTube's own app for TVs. Press OK for this TV's own design." : "This TV's own design. Press OK for a look like YouTube's own app for TVs.", run: () => Look.choose(!Look.tv)},
                {icon: "chat-circle-text", title: "Comments", text: () => Tube.client.key ? "This TV has an API key for reading comments. Press OK to change it." : "YouTube may ask for a free API key before it shows comments. Press OK to add one.", run: () => root.app.askForKey()},
                {icon: "trash", title: "Clear this TV's watch history", text: () => "Your history on YouTube itself does not change.", run: () => sure.ask("Clear the watch history?", "“Continue watching” is emptied too.", [{text: "Clear", danger: true, run: () => Tube.clearHistory()}, {text: "Cancel", run: () => {}}], 1)},
                {icon: "sign-out", title: "Sign out", text: () => "The player keeps its own sign-in until you sign out on YouTube's website there.", run: () => sure.ask("Sign out of YouTube?", "", [{text: "Sign out", danger: true, run: () => Tube.signOut()}, {text: "Cancel", run: () => {}}], 1)},
                {icon: "key", title: "Change the Google API client", text: () => "For when you made a new one in Google Cloud. This also signs you out.", run: () => sure.ask("Remove the API client?", "You will need its ID and secret again.", [{text: "Remove", danger: true, run: () => Tube.forgetClient()}, {text: "Cancel", run: () => {}}], 1)}
            ]
            delegate: SettingRow {
                required property int index
                required property var modelData
                width: list.width
                icon: modelData.icon; title: modelData.title; description: modelData.text()
                onActiveFocusChanged: if (activeFocus) list.currentIndex = index
                onActivated: modelData.run()
            }
        }
    }
    Dialog { id: sure; parent: root.Window.contentItem ? root.app.stage : root; onChosen: (i, o) => o.run() }
}
