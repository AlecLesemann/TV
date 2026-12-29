import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Name and time"
    readonly property string zone: Settings.values["system.timezone"] || ""
    function nice(z) { return z.split("/").pop().replace(/_/g, " ") }
    function pick() {
        App.system.json("Timezones", [], (zones, e) => {
            if (e) { App.report(zones, e); return }
            const regions = [...new Set(zones.filter(z => z.includes("/")).map(z => z.split("/")[0]))]
            App.choose("Region", regions, regions.indexOf(zone.split("/")[0]), (i, o) => {
                if (!o) return
                const inside = zones.filter(z => z.startsWith(o.text + "/")).sort((a, b) => nice(a).localeCompare(nice(b)))
                App.choose("Nearest city", inside.map(z => ({text: nice(z), zone: z})), inside.indexOf(zone), (i, o) => { if (o) Settings.set("system.timezone", o.zone, err => { if (err) App.report(null, err) }) })
            })
        })
    }
    Line {
        icon: "television"
        title: "Name of this TV"
        value: Settings.values["system.name"] || ""
        onActivated: App.edit("Name of this TV", Settings.values["system.name"], {capitalise: true, minLength: 1, maxLength: 32, done: "Save"}, t => Settings.set("system.name", t))
    }
    Line { icon: "globe-hemisphere-west"; title: "Time zone"; value: page.nice(page.zone); onActivated: page.pick() }
    Line { icon: "clock"; kind: "toggle"; title: "24-hour clock"; checked: Settings.values["system.clock_24h"] === true; onToggled: next => Settings.set("system.clock_24h", next) }
    Heading { note: true; text: "The time itself is set over the internet." }
}
