import QtQuick
import TV.UI
import TV.SettingsApp

SettingsPage {
    id: page
    property string profileId
    readonly property var person: App.profiles.find(p => p.id === profileId) || ({})
    property var apps: []
    readonly property var pictures: ["", "smiley", "star", "heart", "rocket", "cat", "dog", "bird", "fish", "flower", "football", "music-notes", "popcorn", "game-controller", "crown", "ghost", "robot", "sun"]
    readonly property var colors: [["Blue", "#3f6fd8"], ["Red", "#c8553d"], ["Green", "#2f9e78"], ["Purple", "#8a5cc9"], ["Gold", "#d18b2c"], ["Pink", "#c24b86"], ["Teal", "#2b93a8"], ["Grey", "#6d7a92"]]
    readonly property var ratings: [["", "No limit"], ["G", "G: everyone"], ["PG", "PG: with guidance"], ["14A", "14A: 14 and older"], ["18A", "18A: 18 and older"]]
    title: person.name || ""

    function change(fields) { App.profileService.call("Update", [profileId, fields], App.report) }
    function newPin(old) {
        let first = ""
        App.pin("Choose a PIN", "4 digits", (value, finish) => {
            if (!first) { first = value; finish(false, "Enter it again to be sure"); return }
            if (value !== first) { first = ""; finish(false, "Those were different. Choose a PIN"); return }
            App.profileService.call("SetPin", [page.profileId, old, value], (r, e) => { finish(!e, e ? e.message : ""); if (!e) App.toast("PIN saved", "lock-key") })
        })
    }
    function oldPin(then) {
        App.pin("Enter the current PIN", "", (value, finish) => {
            App.profileService.call("CheckPin", [page.profileId, value], (ok, e) => { finish(ok === true, e ? e.message : "Wrong PIN"); if (ok === true) then(value) })
        })
    }
    Component.onCompleted: App.apps.json("List", [], (l, e) => { if (!e) apps = l.filter(a => a.installed && !a.hidden) })
    Component { id: allowed; AllowedApps {} }

    Line {
        icon: "textbox"
        title: "Name"
        value: page.person.name || ""
        onActivated: App.edit("Name", page.person.name, {capitalise: true, minLength: 1, maxLength: 24, done: "Save"}, t => page.change({name: t}))
    }
    Line {
        id: pictureLine
        icon: " "
        title: "Picture"
        onActivated: App.choose("Picture", page.pictures.map(p => ({text: p ? p.charAt(0).toUpperCase() + p.slice(1).replace("-", " ") : "First letter of the name", icon: p, picture: p})), page.pictures.indexOf(page.person.avatar || ""), (i, o) => { if (o) page.change({avatar: o.picture}) })
        Avatar { x: 20; anchors.verticalCenter: parent.verticalCenter; size: 54; profile: page.person }
    }
    Line {
        icon: "palette"
        title: "Colour"
        value: (page.colors.find(c => c[1] === page.person.color) || [""])[0]
        onActivated: App.choose("Colour", page.colors.map(c => ({text: c[0], color: c[1]})), page.colors.findIndex(c => c[1] === page.person.color), (i, o) => { if (o) page.change({color: o.color}) })
    }
    Heading { text: "PIN" }
    Line {
        icon: "lock-key"
        title: page.person.has_pin ? "Change PIN" : "Set a PIN"
        description: page.person.has_pin ? "" : "Asked for when someone switches to this profile."
        onActivated: page.person.has_pin ? page.oldPin(old => page.newPin(old)) : page.newPin("")
    }
    Line {
        visible: page.person.has_pin === true
        icon: "lock-key-open"
        kind: "plain"
        title: "Remove PIN"
        onActivated: page.oldPin(old => App.profileService.call("SetPin", [page.profileId, old, ""], App.report))
    }
    Heading { text: "Limits" }
    Line {
        icon: "baby"
        kind: "toggle"
        title: "Kids profile"
        description: "Can't change settings or profiles without a grown-up's PIN."
        checked: page.person.kids === true
        onToggled: next => {
            if (next && !App.profiles.some(p => p.id !== page.profileId && !p.kids)) App.ask("Keep one profile for grown-ups", "Add another profile first. Someone has to be able to change the settings.", ["OK"])
            else page.change({kids: next})
        }
    }
    Heading { note: true; text: page.person.kids && !App.canLock ? "No grown-up has a PIN yet, so nothing is locked. Set one on your own profile." : "" }
    Line {
        icon: "squares-four"
        title: "Allowed apps"
        value: page.person.allowed_apps ? page.person.allowed_apps.length + " allowed" : "All"
        onActivated: App.stack.push(allowed, {profileId: page.profileId, apps: page.apps})
    }
    Line {
        icon: "film-slate"
        title: "Highest age rating"
        description: "For your own films, where a rating is known. Streaming services have their own controls."
        value: (page.ratings.find(r => r[0] === (page.person.max_rating || "")) || ["", page.person.max_rating])[1]
        onActivated: App.choose("Highest age rating", page.ratings.map(r => ({text: r[1], rating: r[0]})), page.ratings.findIndex(r => r[0] === (page.person.max_rating || "")), (i, o) => { if (o) page.change({max_rating: o.rating}) })
    }
    Line {
        icon: "trash"
        kind: "plain"
        danger: true
        title: "Delete this profile"
        onActivated: App.ask("Delete " + page.person.name + "?", "All its sign-ins, history and preferences on this TV are deleted.", [{text: "Delete", go: true, danger: true}, {text: "Cancel"}], (i, o) => {
            if (o && o.go) App.profileService.call("Delete", [page.profileId], (r, e) => { if (e) App.report(r, e); else App.stack.pop() })
        })
    }
}
