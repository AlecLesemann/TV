import QtQuick
import TV.UI

FocusScope {
    id: root
    required property var app
    Backdrop { anchors.fill: parent; tint: "#7a2430"; dimming: 0.5 }
    Row {
        id: who
        x: Theme.marginX; y: Theme.marginY + 20
        spacing: 28
        RoundedImage { width: 96; height: 96; radius: 48; source: Tube.account.image || "" }
        Column {
            anchors.verticalCenter: parent.verticalCenter
            TvText { kind: "title"; text: Tube.account.name || "Your account" }
            TvText { muted: true; text: "Signed in to YouTube on this TV" }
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
            model: [
                {icon: "crown", title: "YouTube Premium: sign in to the player", text: "Videos play in Google Chrome, which needs its own sign-in to know about Premium. Do this once. When you see your account on YouTube, press Home, then open YouTube again.", run: () => root.app.signInToPlayer()},
                {icon: "trash", title: "Clear this TV's watch history", text: "Your history on YouTube itself does not change.", run: () => sure.ask("Clear the watch history?", "“Continue watching” is emptied too.", [{text: "Clear", danger: true, run: () => Tube.clearHistory()}, {text: "Cancel", run: () => {}}], 1)},
                {icon: "sign-out", title: "Sign out", text: "The player keeps its own sign-in until you sign out on YouTube's website there.", run: () => sure.ask("Sign out of YouTube?", "", [{text: "Sign out", danger: true, run: () => Tube.signOut()}, {text: "Cancel", run: () => {}}], 1)},
                {icon: "key", title: "Change the Google API client", text: "For when you made a new one in Google Cloud. This also signs you out.", run: () => sure.ask("Remove the API client?", "You will need its ID and secret again.", [{text: "Remove", danger: true, run: () => Tube.forgetClient()}, {text: "Cancel", run: () => {}}], 1)}
            ]
            delegate: SettingRow {
                required property int index
                required property var modelData
                width: list.width
                icon: modelData.icon; title: modelData.title; description: modelData.text
                onActiveFocusChanged: if (activeFocus) list.currentIndex = index
                onActivated: modelData.run()
            }
        }
    }
    Dialog { id: sure; parent: root.Window.contentItem ? root.app.stage : root; onChosen: (i, o) => o.run() }
}
