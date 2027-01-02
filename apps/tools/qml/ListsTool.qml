import QtQuick
import TV.UI

ListTool {
    id: page
    title: name
    subtitle: "Add to it from a phone too: Lists, on the phone remote."
    property string name: (App.value("lists")[0] || ["Lists"])[0]
    readonly property var lists: App.value("lists")
    readonly property var lines_: (lists.find(l => l[0] === name) || [name, []])[1]
    function write(lines) { App.set("lists", lists.map(l => l[0] === name ? [name, lines] : l)) }
    function add() { App.edit(name, "", {hint: "Add something", done: "Add", minLength: 1, maxLength: 120, capitalise: true}, t => write(lines_.concat([[t, false]]))) }
    function menu() {
        App.choose("Lists", lists.map(l => ({text: l[0], name: l[0]})).concat([{text: "New list", make: true}]).concat(lists.length > 1 ? [{text: "Delete “" + name + "”", drop: true}] : []), lists.findIndex(l => l[0] === name), (i, o) => {
            if (!o) return
            if (o.make) App.edit("Name of the list", "", {minLength: 1, maxLength: 30, done: "Make it", capitalise: true}, n => { if (!lists.some(l => l[0] === n)) App.set("lists", lists.concat([[n, []]])); page.name = n })
            else if (o.drop) { const rest = lists.filter(l => l[0] !== name); App.set("lists", rest); page.name = rest[0][0] }
            else page.name = o.name
        })
    }
    Line { icon: "plus"; kind: "plain"; title: "Add something"; onActivated: page.add() }
    Repeater {
        model: page.lines_.length
        Line {
            id: line
            required property int index
            readonly property var entry: page.lines_[index] || ["", false]
            icon: entry[1] ? "check-square" : "square"
            kind: "plain"
            title: entry[0]
            opacity: entry[1] ? 0.55 : 1
            hasMenu: true
            onActivated: page.write(page.lines_.map((l, i) => i === index ? [l[0], !l[1]] : l))
            onMenuRequested: App.choose(entry[0], ["Delete"], -1, i => { if (i === 0) page.write(page.lines_.filter((l, k) => k !== line.index)) })
        }
    }
    Heading { text: " " }
    Line { visible: page.lines_.some(l => l[1]); icon: "broom"; kind: "plain"; title: "Clear what is ticked"; onActivated: page.write(page.lines_.filter(l => !l[1])) }
    Line { icon: "list-checks"; title: "Other lists"; value: page.lists.length > 1 ? String(page.lists.length - 1) : ""; onActivated: page.menu() }
}
