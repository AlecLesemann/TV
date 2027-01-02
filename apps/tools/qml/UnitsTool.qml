import QtQuick
import TV.UI
import "logic.js" as Logic

ListTool {
    id: page
    title: "Units"
    property int kind: 0
    property int from: 7
    property real amount: 1
    readonly property var units: Logic.units[kind][1]
    Line { icon: "ruler"; title: "What"; value: Logic.units[page.kind][0]; onActivated: App.choose("What do you want to convert?", Logic.units.map(u => u[0]), page.kind, (i, o) => { if (o) { page.from = 0; page.kind = i } }) }
    Line { icon: "pencil-simple"; title: "Amount"; value: Logic.show(page.amount); onActivated: App.edit("Amount", "", {maxLength: 16, minLength: 1}, t => { const v = Logic.calculate(t.replace(",", ".")); if (v !== null) page.amount = v; else App.ask("That isn't a number", "", ["OK"]) }) }
    Line { icon: "arrows-left-right"; title: "Unit"; value: page.units[page.from][0]; onActivated: App.choose("Unit", page.units.map(u => u[0]), page.from, (i, o) => { if (o) page.from = i }) }
    Heading { text: "Is the same as" }
    Repeater {
        model: page.units.length
        Line { required property int index; visible: index !== page.from; kind: "info"; title: page.units[index] ? page.units[index][0] : ""; value: page.units[index] ? Logic.show(Number(Logic.convert(page.amount, page.units[page.from], page.units[index]).toPrecision(7))) : "" }
    }
}
