import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

// What the home screen shows, for the profile in use.
SettingsPage {
    id: page
    title: "Home screen"
    subtitle: App.profile ? "For " + App.profile.name + "'s profile" : ""
    property var apps: []
    readonly property var place: Settings.values["weather.place"] || []
    readonly property var event: Settings.values["home.countdown"] || []
    readonly property var rows: [["watching", "Continue watching"], ["recent", "Recently watched"], ["opened", "Recently opened"], ["suggested", "From your library"], ["discover", "Get more apps"]]
    readonly property var hiddenRows: Settings.values["home.hidden_rows"] || []
    readonly property var hiddenApps: Settings.values["home.hidden_apps"] || []
    readonly property var months: ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    function without(list, id) { return list.filter(x => x !== id) }
    function load() { App.apps.json("List", [], (l, e) => { if (!e) apps = l.filter(a => a.installed && !a.hidden && a.kind !== "runtime") }) }
    Component.onCompleted: load()
    Towns { id: towns; onBusyChanged: page.busy = busy }

    function countdown() {
        App.edit("Count down to what?", event[0] || "", {hint: "For example: Emma's birthday", done: "Next", minLength: 1, maxLength: 40, capitalise: true}, name => {
            const now = Clock.now, was = event[1] ? event[1].split("-").map(Number) : []
            App.choose("Which month?", months, was[1] ? was[1] - 1 : now.getMonth(), (m, o) => {
                if (!o) return
                const days = new Date(2028, m + 1, 0).getDate()
                App.choose(months[m], Array.from({length: days}, (x, d) => ({text: String(d + 1)})), was[2] ? was[2] - 1 : 0, (d, o) => {
                    if (!o) return
                    App.ask("Every year?", "", [{text: "Every year", icon: "repeat"}, {text: "Only once"}], (i, o) => {
                        if (!o) return
                        let year = now.getFullYear()
                        if (new Date(year, m, d + 1) < new Date(year, now.getMonth(), now.getDate())) year++
                        Settings.set("home.countdown", [name, year + "-" + String(m + 1).padStart(2, "0") + "-" + String(d + 1).padStart(2, "0"), i === 0])
                    })
                })
            })
        })
    }
    function city() {
        const all = TimeZones.list()
        App.choose("Second clock", [{text: "Off", id: ""}].concat(all.map(z => ({text: z.name, id: z.id}))), 1 + all.findIndex(z => z.id === Settings.values["home.second_clock"]), (i, o) => { if (o) Settings.set("home.second_clock", o.id) })
    }

    Line {
        icon: "cloud-sun"; title: "Weather"
        description: page.place.length === 3 ? "Beside the clock. Choose it there for the next days." : "From Open-Meteo.com, which receives the town's position"
        value: page.place.length !== 3 ? "Choose a town" : Settings.values["home.weather"] ? page.place[0] : "Off"
        onActivated: if (page.place.length !== 3) towns.find(); else App.choose("Weather", ["Show beside the clock", "Don't show here", "Choose another town"], Settings.values["home.weather"] ? 0 : 1, (i, o) => { if (i === 2) towns.find(); else if (o) Settings.set("home.weather", i === 0) })
    }
    Line { icon: "shuffle"; kind: "toggle"; title: "“Surprise me” button"; description: "Plays something from your library"; checked: Settings.values["home.surprise"] === true; onToggled: next => Settings.set("home.surprise", next) }
    Line { icon: "hand-waving"; kind: "toggle"; title: "Greeting"; description: "“Good evening, " + (App.profile ? App.profile.name : "") + "”"; checked: Settings.values["home.greeting"] === true; onToggled: next => Settings.set("home.greeting", next) }
    Line {
        icon: "confetti"; title: "Countdown"
        value: page.event[0] || "Off"
        onActivated: if (!page.event.length) page.countdown(); else App.choose("Countdown", ["Change it", "Off"], -1, (i, o) => { if (i === 0) page.countdown(); else if (i === 1) Settings.set("home.countdown", []) })
    }
    Line { icon: "note"; title: "Note"; description: "A short message for everyone who uses this profile"; value: Settings.values["home.note"] || "None"; onActivated: App.edit("Note", Settings.values["home.note"], {hint: "Leave it empty for no note", done: "Save", maxLength: 80, capitalise: true}, t => Settings.set("home.note", t.trim())) }
    Line { icon: "globe"; title: "Second clock"; value: (Settings.values["home.second_clock"] || "Off").split("/").pop().replace(/_/g, " "); onActivated: page.city() }
    Line {
        icon: "rocket-launch"; title: "Open when the TV starts"
        value: (page.apps.find(a => a.id === Settings.values["home.start_app"]) || {name: "Home screen"}).name
        onActivated: App.choose("Open when the TV starts", [{text: "Home screen", id: ""}].concat(page.apps.map(a => ({text: a.name, id: a.id}))), 1 + page.apps.findIndex(a => a.id === Settings.values["home.start_app"]), (i, o) => { if (o) Settings.set("home.start_app", o.id) })
    }
    Heading { text: "Rows" }
    Repeater {
        model: page.rows
        Line {
            required property var modelData
            kind: "toggle"
            title: modelData[1]
            checked: page.hiddenRows.indexOf(modelData[0]) < 0
            onToggled: next => Settings.set("home.hidden_rows", next ? page.without(page.hiddenRows, modelData[0]) : page.hiddenRows.concat([modelData[0]]))
        }
    }
    Heading { text: "Apps on the home screen" }
    Repeater {
        model: page.apps
        Line {
            required property var modelData
            kind: "toggle"
            title: modelData.name
            picture: modelData.icon_path || ""
            checked: page.hiddenApps.indexOf(modelData.id) < 0
            onToggled: next => Settings.set("home.hidden_apps", next ? page.without(page.hiddenApps, modelData.id) : page.hiddenApps.concat([modelData.id]))
        }
    }
    Heading { note: true; text: "Apps you hide stay on the Apps page and in search." }
}
