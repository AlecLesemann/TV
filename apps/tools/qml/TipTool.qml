import QtQuick
import TV.UI
import "logic.js" as Logic

ListTool {
    id: page
    title: "Tip and split"
    property real bill: 50
    property int tip: 15
    property int people: 2
    readonly property real all: bill * (1 + tip / 100)
    Line { icon: "receipt"; title: "The bill"; value: Logic.show(page.bill, 2); onActivated: App.edit("The bill", "", {hint: "For example 62.40", maxLength: 12, minLength: 1, done: "Done"}, t => { const v = Logic.calculate(t.replace(",", ".")); if (v > 0) page.bill = v; else App.ask("That isn't an amount", "", ["OK"]) }) }
    Line { icon: "percent"; kind: "slider"; title: "Tip"; from: 0; to: 30; step: 1; number: page.tip; onMoved: n => page.tip = n }
    Line { icon: "users"; kind: "slider"; title: "People"; from: 1; to: 20; step: 1; suffix: ""; number: page.people; onMoved: n => page.people = n }
    Heading { text: " " }
    Item {
        width: parent.width; height: 220
        Row {
            x: 28; spacing: 90
            Repeater {
                model: [["Tip", page.all - page.bill], ["With the tip", page.all], ["Each pays", page.all / page.people]]
                Column { required property int index; required property var modelData; TvText { text: modelData[0]; muted: true } TvText { text: Logic.show(modelData[1], 2); kind: "display"; color: index === 2 ? Theme.accent : Theme.text } }
            }
        }
    }
}
