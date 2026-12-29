import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Power and screensaver"
    readonly property var actions: [["menu", "Ask what to do"], ["sleep", "Sleep"], ["off", "Turn off"]]
    readonly property var styles: [["clock", "Clock"], ["photos", "My photos"], ["art", "Moving art"]]
    function minutes(n) { return n === 0 ? "Never" : n < 60 ? n + " minutes" : n === 60 ? "1 hour" : n / 60 + " hours" }
    function pick(title, key, values, text) { App.choose(title, values.map(v => ({text: text(v), v: v})), values.indexOf(Settings.values[key]), (i, o) => { if (o) Settings.set(key, o.v) }) }

    Line {
        icon: "power"
        title: "Power button"
        value: (page.actions.find(a => a[0] === Settings.values["power.button_action"]) || page.actions[0])[1]
        onActivated: App.choose("Power button", page.actions.map(a => ({text: a[1], v: a[0]})), page.actions.findIndex(a => a[0] === Settings.values["power.button_action"]), (i, o) => { if (o) Settings.set("power.button_action", o.v) })
    }
    Line {
        icon: "moon"
        title: "Sleep when not used"
        description: "Never while something is playing"
        value: page.minutes(Settings.values["power.sleep_after_minutes"] || 0)
        onActivated: page.pick("Sleep when not used", "power.sleep_after_minutes", [0, 15, 30, 60, 120, 240, 480], page.minutes)
    }
    Line {
        icon: "timer"
        title: "Sleep timer"
        description: "Goes to sleep once, even while something is playing"
        onActivated: App.choose("Sleep in", [0, 15, 30, 45, 60, 90, 120].map(m => ({text: m ? page.minutes(m).replace("1.5 hours", "1½ hours") : "Off", m: m})), -1, (i, o) => {
            if (o) App.power.call("SetSleepTimer", [o.m], (r, e) => { if (e) App.report(r, e); else App.toast(o.m ? "Sleeping in " + o.text : "Sleep timer off", "timer") })
        })
    }
    Heading { text: "Screensaver" }
    Line { icon: "image"; kind: "toggle"; title: "Screensaver"; description: "Protects the screen from burn-in"; checked: Settings.values["screensaver.enabled"] === true; onToggled: next => Settings.set("screensaver.enabled", next) }
    Line {
        enabled: Settings.values["screensaver.enabled"] === true
        icon: "clock"
        title: "Start after"
        value: page.minutes(Settings.values["screensaver.after_minutes"] || 5)
        onActivated: page.pick("Start after", "screensaver.after_minutes", [1, 2, 5, 10, 15, 30, 60], page.minutes)
    }
    Line {
        enabled: Settings.values["screensaver.enabled"] === true
        icon: "images"
        title: "Show"
        value: (page.styles.find(a => a[0] === Settings.values["screensaver.style"]) || page.styles[0])[1]
        onActivated: App.choose("Show", page.styles.map(a => ({text: a[1], v: a[0]})), page.styles.findIndex(a => a[0] === Settings.values["screensaver.style"]), (i, o) => { if (o) Settings.set("screensaver.style", o.v) })
    }
    Heading { text: "Now" }
    Line { icon: "moon-stars"; kind: "plain"; title: "Sleep"; onActivated: App.power.call("Sleep", [], App.report) }
    Line { icon: "arrow-clockwise"; kind: "plain"; title: "Restart"; onActivated: App.ask("Restart the TV?", "", [{text: "Restart", go: true}, {text: "Cancel"}], (i, o) => { if (o && o.go) App.power.call("Restart", [], App.report) }) }
    Line { icon: "power"; kind: "plain"; title: "Turn off"; onActivated: App.ask("Turn off the TV?", "", [{text: "Turn off", go: true}, {text: "Cancel"}], (i, o) => { if (o && o.go) App.power.call("PowerOff", [], App.report) }) }
}
