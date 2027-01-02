import QtQuick
import TV.UI

// For people without a server on this TV, who may not know that they need one.
FocusScope {
    id: root
    signal connect()
    signal leave()
    Keys.onBackPressed: leave()

    Backdrop { anchors.fill: parent; tint: "#8a6400"; dimming: 0.3 }
    Column {
        anchors.centerIn: parent
        width: 1300
        spacing: 28
        TvText { kind: "title"; text: "Watch your own films and series here" }
        TvText { width: parent.width; wrapMode: Text.WordWrap; muted: true; lineHeight: 1.3
            text: "Plex plays the films, series and music that you keep as files on a computer. It brings no films of its own here, so without files there is nothing to watch." }
        Item { width: 1; height: 4 }
        Repeater {
            model: [
                {icon: "desktop", title: "Install Plex Media Server", text: "It is free. On the computer with your files, go to plex.tv/media-server-downloads."},
                {icon: "folder-open", title: "Show it your folders", text: "It asks for a free Plex account, and then for the folders with your films, series and music."},
                {icon: "television", title: "Connect this TV", text: "Press Connect below. You get a code to type in at plex.tv/link. The computer must be on while you watch."}
            ]
            Row {
                id: step
                required property var modelData
                required property int index
                spacing: 32
                Rectangle { width: 92; height: 92; radius: 46; color: Theme.surfaceStrong; Icon { anchors.centerIn: parent; name: step.modelData.icon; size: 46; color: Theme.text } }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    TvText { text: (step.index + 1) + ".  " + step.modelData.title; font.weight: Font.Bold }
                    TvText { width: 1170; wrapMode: Text.WordWrap; kind: "caption"; muted: true; text: step.modelData.text }
                }
            }
        }
        Item { width: 1; height: 4 }
        Row {
            spacing: 24
            Keys.onLeftPressed: go.forceActiveFocus()
            Keys.onRightPressed: later.forceActiveFocus()
            TvButton { id: go; focus: true; icon: "link"; text: "Connect"; primary: true; onActivated: root.connect() }
            TvButton { id: later; text: "Not now"; onActivated: root.leave() }
        }
    }
}
