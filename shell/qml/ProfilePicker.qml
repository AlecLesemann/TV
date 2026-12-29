import QtQuick
import TV.UI

// "Who's watching?" Also creates profiles. Changing PINs and details is in Settings.
Modal {
    id: root
    signal done()
    scrim: Theme.bg
    readonly property bool mayAdd: Tv.profiles.length < 8 && !(Tv.profile && Tv.profile.kids && Tv.guardian)
    property var asking: null
    readonly property var colors: ["#3f6fd8", "#c8553d", "#2f9e78", "#8a5cc9", "#d18b2c", "#c24b86", "#2b93a8", "#6d7a92"]
    onDismissed: done()

    function pick(p) {
        if (p.has_pin && p.id !== Tv.activeProfile || p.has_pin && !Tv.profile) { asking = p; pin.ask("Enter " + p.name + "'s PIN"); return }
        if (p.id === Tv.activeProfile && !p.has_pin) { finish(); return }
        if (p.has_pin) { asking = p; pin.ask("Enter " + p.name + "'s PIN"); return }
        Tv.activate(p.id, "", e => { if (e) message.ask("Couldn't switch profile", e.message, ["OK"]); else finish() })
    }
    function finish() { close(); done() }

    Column {
        anchors.centerIn: parent
        spacing: 72
        TvText { anchors.horizontalCenter: parent.horizontalCenter; text: "Who's watching?"; kind: "display" }
        ListView {
            id: list
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(contentWidth, root.width - 2 * Theme.marginX)
            height: 300
            orientation: ListView.Horizontal
            spacing: 48
            focus: true
            keyNavigationEnabled: true
            highlightMoveDuration: Theme.normal
            boundsBehavior: Flickable.StopAtBounds
            model: Tv.profiles.concat(root.mayAdd ? [{id: "", name: "Add profile"}] : [])
            currentIndex: Math.max(0, Tv.profiles.findIndex(p => p.id === Tv.activeProfile))
            delegate: Focusable {
                id: person
                required property int index
                required property var modelData
                width: 210
                height: 300
                Accessible.name: modelData.name
                onActiveFocusChanged: if (activeFocus) list.currentIndex = index
                onActivated: modelData.id === "" ? name.edit("Name this profile", "", {hint: "Name", capitalise: true, minLength: 1, maxLength: 24, done: "Next"}) : root.pick(modelData)
                Item {
                    y: 16
                    width: 190; height: 190
                    anchors.horizontalCenter: parent.horizontalCenter
                    scale: person.focused ? 1.08 : 1
                    Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.easing } }
                    FocusRing { shown: person.focused; radius: 95 }
                    Avatar { visible: person.modelData.id !== ""; size: 190; profile: person.modelData }
                    Rectangle {
                        visible: person.modelData.id === ""
                        anchors.fill: parent
                        radius: 95
                        color: Theme.surfaceStrong
                        Icon { anchors.centerIn: parent; name: "plus"; size: 72 }
                    }
                }
                Row {
                    anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
                    spacing: 10
                    Icon { visible: person.modelData.has_pin === true; name: "lock-simple"; size: 26; color: Theme.textDim; anchors.verticalCenter: parent.verticalCenter }
                    TvText { text: person.modelData.name; muted: !person.focused; width: Math.min(implicitWidth, 200) }
                }
            }
        }
    }
    PinEntry {
        id: pin
        onEntered: value => Tv.activate(root.asking.id, value, e => {
            if (!e) { succeed(); root.finish() }
            else fail(e.name === "Denied" ? "That PIN isn't right" : e.message)
        })
    }
    property string newName
    TextEntry { id: name; onAccepted: text => { root.newName = text.trim() || "Guest"; kind.ask("Who is " + root.newName + "?", "", [{text: "An adult", icon: "user"}, {text: "A child", icon: "baby", description: "Only apps you allow in Settings, and nothing can be installed"}]) } }
    Dialog {
        id: kind
        onChosen: index => {
            const p = {name: root.newName, color: root.colors[Tv.profiles.length % root.colors.length], kids: index === 1}
            Tv.createProfile(p, (id, e) => { if (e) message.ask("Couldn't add the profile", e.message, ["OK"]) })
        }
    }
    Dialog { id: message }
}
