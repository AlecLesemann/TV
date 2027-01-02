import QtQuick
import TV.System
import TV.UI

FocusScope {
    id: root
    required property var app
    Backdrop { anchors.fill: parent; tint: "#8a6400"; dimming: 0.5 }
    TvText { id: title; x: Theme.marginX; y: Theme.marginY + 10; kind: "title"; text: "Your Plex servers" }
    TvText { x: Theme.marginX; anchors.top: title.bottom; muted: true; text: root.app.servers.length > 1 ? "Choose the one to show." : "The computer with your films must be on while you watch." }
    TvList {
        x: Theme.marginX; y: 240
        width: 1200; height: parent.height - y
        focus: true
        spacing: 12
        clip: true
        model: KeyedModel {
            items: root.app.servers.map(s => ({id: s.id, icon: s.id === root.app.serverId ? "check-circle" : "hard-drives", title: s.name, text: s.available ? s.id === root.app.serverId ? "Shown now" : "Ready" : "Not reachable"})).concat([
                {id: "add", icon: "link", title: "Connect again", text: "With a code from plex.tv/link. Finds new servers, or adds those of another account."},
                {id: "out", icon: "sign-out", title: "Sign out", text: "Removes these servers and their sign-in from this TV. Your files stay where they are."}])
        }
        delegate: SettingRow {
            required property var modelData
            icon: modelData.icon; title: modelData.title; description: modelData.text
            onActivated: {
                if (modelData.id === "add") root.app.connectServer()
                else if (modelData.id === "out") sure.ask("Sign out of Plex?", "", [{text: "Sign out", danger: true, run: () => root.signOut()}, {text: "Cancel", run: () => {}}], 1)
                else Settings.set("plex.server", modelData.id)
            }
        }
    }
    function signOut() { for (const s of app.servers) Library.service.call("RemoveSource", [s.id]) }
    Dialog { id: sure; onChosen: (i, o) => o.run() }
}
