import QtQuick
import TV.System
import TV.UI
import "logic.js" as Logic

ListTool {
    id: page
    title: "Timers"
    subtitle: "They count on and ring over any app."
    property double now: Date.now()
    readonly property var timers: Rings.of("timer")
    function say(m) { return m < 60 ? m + (m === 1 ? " minute" : " minutes") : Math.floor(m / 60) + (m < 120 ? " hour" : " hours") + (m % 60 ? " " + m % 60 + " min" : "") }
    function start(m) { Rings.add("timer", say(m), Date.now() + m * 60000, [], m * 60000); now = Date.now() }
    Timer { interval: 250; repeat: true; running: page.visible && page.timers.length > 0; triggeredOnStart: true; onTriggered: page.now = Date.now() }
    Repeater {
        model: page.timers.map(t => t.id)
        Line {
            id: line
            required property string modelData
            readonly property var t: page.timers.find(x => x.id === modelData) || ({})
            icon: "timer"
            title: Logic.span(t.at - page.now)
            value: t.name || ""
            onActivated: App.choose(t.name, ["One more minute", "Name it", "Stop it"], -1, i => {
                if (i === 0) Rings.put(Object.assign({}, t, {at: t.at + 60000, length: t.length + 60000}))
                else if (i === 1) App.edit("What is it for?", "", {maxLength: 40, minLength: 1, done: "Save", capitalise: true}, n => Rings.put(Object.assign({}, t, {name: n})))
                else if (i === 2) Rings.remove(t.id)
            })
            Rectangle { anchors { left: parent.left; bottom: parent.bottom; leftMargin: 24; bottomMargin: 6 } height: 4; radius: 2; color: Theme.accent; width: (parent.width - 48) * Math.max(0, Math.min(1, (line.t.at - page.now) / (line.t.length || 1))) }
        }
    }
    Heading { text: "Start one" }
    Line { icon: "pencil-simple"; kind: "plain"; title: "Another length"; onActivated: App.pickLength("How long?", 0, 12, (h, m) => page.start(h * 60 + m)) }
    Repeater {
        model: [1, 3, 5, 10, 15, 20, 30, 45, 60, 90]
        Line { required property int modelData; icon: "play"; kind: "plain"; title: page.say(modelData); onActivated: page.start(modelData) }
    }
}
