import QtQuick
import TV.System
import TV.UI

ListTool {
    id: page
    title: "Alarms"
    subtitle: "They ring over any app. The TV has to be on; the screensaver or a dark screen is fine."
    readonly property var alarms: Rings.of("alarm").sort((a, b) => { const x = new Date(a.at), y = new Date(b.at); return x.getHours() * 60 + x.getMinutes() - y.getHours() * 60 - y.getMinutes() })
    readonly property var patterns: [["Once", []], ["Every day", [0, 1, 2, 3, 4, 5, 6]], ["Weekdays", [1, 2, 3, 4, 5]], ["Weekends", [0, 6]]].concat([1, 2, 3, 4, 5, 6, 0].map(d => [Qt.locale("en_US").dayName(d), [d]]))
    function add() {
        App.pickTime("Ring at", 7, 0, (h, m) => App.choose("How often?", patterns.map(p => p[0]), 0, (i, o) => { if (o) Rings.add("alarm", "Alarm", Rings.next(h, m, patterns[i][1]), patterns[i][1]) }))
    }
    function change(a) {
        const t = new Date(a.at), put = o => Rings.put(Object.assign({}, a, {on: true}, o))
        App.choose(Clock.format(t), [a.on ? "Turn off" : "Turn on", "Change the time", "How often", "Name", "Delete"], -1, i => {
            if (i === 0) put({on: !a.on, at: Rings.next(t.getHours(), t.getMinutes(), a.days)})
            else if (i === 1) App.pickTime("Ring at", t.getHours(), t.getMinutes(), (h, m) => put({at: Rings.next(h, m, a.days)}))
            else if (i === 2) App.choose("How often?", patterns.map(p => p[0]), -1, (j, o) => { if (o) put({days: patterns[j][1], at: Rings.next(t.getHours(), t.getMinutes(), patterns[j][1])}) })
            else if (i === 3) App.edit("Name", a.name, {maxLength: 40, minLength: 1, done: "Save", capitalise: true}, n => put({name: n}))
            else if (i === 4) Rings.remove(a.id)
        })
    }
    Line { icon: "plus"; kind: "plain"; title: "New alarm"; onActivated: page.add() }
    Repeater {
        model: page.alarms
        Line {
            required property var modelData
            icon: modelData.on ? "alarm" : "bell-slash"
            title: Clock.format(new Date(modelData.at)) + (modelData.name !== "Alarm" ? "  " + modelData.name : "")
            description: App.repeats(modelData.days) || (modelData.on ? App.day(modelData.at) : "")
            value: modelData.on ? "On" : "Off"
            onActivated: page.change(modelData)
        }
    }
}
