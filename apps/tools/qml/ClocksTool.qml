import QtQuick
import TV.System
import TV.UI

ListTool {
    id: page
    title: "World clock"
    readonly property var chosen: App.value("clocks")
    readonly property var zones: TimeZones.list()
    readonly property string here: Settings.values["system.timezone"] || ""
    function name(id) { return (zones.find(z => z.id === id) || {name: id.split("/").pop().replace(/_/g, " ")}).name }
    function apart(id) {
        const day = z => TimeZones.format(Clock.now, z, "yyyy-MM-dd"), a = day(here), b = day(id), now = zones.find(z => z.id === here), then = zones.find(z => z.id === id)
        const h = now && then ? (then.offset - now.offset) / 3600 : null
        return (b > a ? "Tomorrow" : b < a ? "Yesterday" : "Today") + (h === null ? "" : h === 0 ? ", the same time" : ", " + Math.abs(h) + (Math.abs(h) === 1 ? " hour " : " hours ") + (h > 0 ? "ahead" : "behind"))
    }
    TvText { x: 28; height: 170; verticalAlignment: Text.AlignVCenter; text: Clock.time; kind: "display"; font.pixelSize: 130 }
    Repeater {
        model: page.chosen
        Line {
            required property string modelData
            icon: { const h = Number(TimeZones.format(Clock.now, modelData, "H")); return h >= 7 && h < 19 ? "sun" : "moon" }
            title: page.name(modelData)
            description: page.apart(modelData)
            value: TimeZones.format(Clock.now, modelData, Clock.h24 ? "HH:mm" : "h:mm AP")
            onActivated: App.choose(title, ["Remove"], -1, i => { if (i === 0) App.set("clocks", page.chosen.filter(z => z !== modelData)) })
        }
    }
    Line { icon: "plus"; kind: "plain"; title: "Add a city"; onActivated: { const rest = page.zones.filter(z => page.chosen.indexOf(z.id) < 0); App.choose("Which city?", rest.map(z => z.name), -1, (i, o) => { if (o) App.set("clocks", page.chosen.concat([rest[i].id])) }) } }
}
