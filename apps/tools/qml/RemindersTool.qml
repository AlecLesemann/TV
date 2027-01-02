import QtQuick
import TV.System
import TV.UI

ListTool {
    id: page
    title: "Reminders"
    subtitle: "They come up over any app, or when the TV is next turned on."
    readonly property var list: Rings.of("reminder")
    function when(then) {
        const n = Clock.now, days = Array.from({length: 21}, (x, i) => new Date(n.getFullYear(), n.getMonth(), n.getDate() + i))
        App.choose("Which day?", days.map(d => App.day(d.getTime())), 0, (i, o) => {
            if (o) App.pickTime("At what time?", Math.min(23, n.getHours() + 1), 0, (h, m) => then(new Date(days[i].getFullYear(), days[i].getMonth(), days[i].getDate(), h, m)))
        })
    }
    function add() {
        App.edit("Remind you of what?", "", {minLength: 1, maxLength: 100, done: "Next", capitalise: true}, text => when(at => App.choose("Again?", ["Only once", "Every day", "Every week"], 0, (i, o) => {
            if (!o) return
            if (at.getTime() <= Date.now() && !i) { App.ask("That time has passed", "", ["OK"]); return }
            const days = i === 1 ? [0, 1, 2, 3, 4, 5, 6] : i === 2 ? [at.getDay()] : []
            Rings.add("reminder", text, at.getTime() > Date.now() ? at.getTime() : Rings.next(at.getHours(), at.getMinutes(), days), days)
        })))
    }
    Line { icon: "plus"; kind: "plain"; title: "New reminder"; onActivated: page.add() }
    Repeater {
        model: page.list
        Line {
            required property var modelData
            icon: "bell"
            title: modelData.name
            description: App.when(modelData.at) + (modelData.days.length ? ", every " + (modelData.days.length === 1 ? "week" : "day") : "")
            onActivated: App.choose(modelData.name, ["Change the time", "Delete"], -1, i => { const r = modelData; if (i === 0) page.when(at => Rings.put(Object.assign({}, r, {at: at.getTime(), days: r.days.length === 1 ? [at.getDay()] : r.days}))); else if (i === 1) Rings.remove(r.id) })
        }
    }
}
