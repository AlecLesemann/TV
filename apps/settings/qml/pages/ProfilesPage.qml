import QtQuick
import TV.UI
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Profiles"
    subtitle: "Everyone gets their own sign-ins, history and preferences."
    Component { id: editor; ProfileEditor {} }
    KeyedModel { id: model }
    function sync() { model.sync(App.profiles, "id") }
    Component.onCompleted: sync()
    Connections { target: App; function onProfilesChanged() { page.sync() } }

    Repeater {
        model: model
        Line {
            id: line
            required property string entry
            readonly property var person: JSON.parse(entry)
            icon: " "
            title: person.name
            description: [person.id === App.activeId ? "Watching now" : "", person.kids ? "Kids" : "", person.has_pin ? "PIN" : ""].filter(x => x).join("  ·  ")
            onActivated: App.stack.push(editor, {profileId: person.id})
            Avatar { x: 20; anchors.verticalCenter: parent.verticalCenter; size: 54; profile: line.person }
        }
    }
    Line {
        icon: "plus-circle"
        kind: "plain"
        title: "Add a profile"
        enabled: App.profiles.length < 8
        onActivated: App.edit("Name this profile", "", {hint: "Name", capitalise: true, minLength: 1, maxLength: 24, done: "Add"}, name => {
            App.profileService.call("Create", [{name: name}], (id, e) => { if (e) App.report(id, e); else { App.loadProfiles(); App.stack.push(editor, {profileId: id}) } })
        })
    }
}
