import QtQuick
import TV.UI
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Allowed apps"
    property string profileId
    property var apps: []
    readonly property var person: App.profiles.find(p => p.id === profileId) || ({})
    readonly property var allowed: person.allowed_apps || null
    subtitle: person.name || ""
    function save(list) { App.profileService.call("Update", [profileId, {allowed_apps: list}], App.report) }
    Line {
        icon: "squares-four"
        kind: "toggle"
        title: "Allow every app"
        description: "Including ones installed later"
        checked: page.allowed === null
        onToggled: next => page.save(next ? null : page.apps.map(a => a.id))
    }
    Repeater {
        model: page.apps
        Line {
            required property var modelData
            kind: "toggle"
            title: modelData.name
            picture: modelData.icon_path || ""
            visible: page.allowed !== null
            checked: page.allowed !== null && page.allowed.indexOf(modelData.id) >= 0
            onToggled: next => page.save(next ? page.allowed.concat([modelData.id]) : page.allowed.filter(x => x !== modelData.id))
        }
    }
}
