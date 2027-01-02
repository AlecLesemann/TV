import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Power and screensaver"
    readonly property var actions: [["menu", "Ask what to do"], ["sleep", "Sleep"], ["off", "Turn off"]]
    readonly property var styles: [["clock", "Clock"], ["photos", "My photos"], ["art", "Moving art"]]
    readonly property int timer: App.power.props.SleepTimer || 0
    readonly property var place: Settings.values["weather.place"] || []
    // Tests point this at a stand-in.
    readonly property string weatherApi: (Application.arguments.find(a => a.startsWith("--weather-api=")) || "=https://geocoding-api.open-meteo.com").replace(/^[^=]*=/, "")
    function findTown() {
        App.edit("Your town", "", {hint: "For the weather", done: "Search", minLength: 2, maxLength: 60, capitalise: true}, text => {
            const x = new XMLHttpRequest()
            busy = true
            x.onreadystatechange = () => {
                if (x.readyState !== XMLHttpRequest.DONE) return
                busy = false
                let found = null
                try { if (x.status === 200) found = JSON.parse(x.responseText).results || [] } catch (e) {}
                if (!found) App.ask("The town search didn't answer", "Check the TV's internet connection and try again.", ["OK"])
                else if (!found.length) App.ask("No town found", "Check the spelling, or try a larger town nearby. Leave out the province or country.", ["OK"])
                else App.choose("Which one?", found.map(f => ({text: [f.name, f.admin1, f.country].filter(Boolean).join(", "), place: [f.name, f.latitude, f.longitude]})), -1,
                                (i, o) => { if (o) Settings.set("weather.place", o.place) })
            }
            x.open("GET", weatherApi + "/v1/search?count=8&language=en&format=json&name=" + encodeURIComponent(text.trim()))
            x.send()
        })
    }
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
        value: !page.timer ? "" : page.timer < 0 ? "When the video ends" : page.minutes(page.timer)
        onActivated: App.choose("Sleep in", [0, 15, 30, 45, 60, 90, 120, -1].map(m => ({text: m < 0 ? "When the video ends" : m ? page.minutes(m).replace("1.5 hours", "1½ hours") : "Off", m: m})), -1, (i, o) => {
            if (o && o.m < 0) App.power.call("SleepAfterVideo", [true], (r, e) => { if (e) App.report(r, e); else App.toast("Sleeping when the video ends. Works in YouTube and with your own videos.", "timer") })
            else if (o) App.power.call("SetSleepTimer", [o.m], (r, e) => { if (e) App.report(r, e); else App.toast(o.m ? "Sleeping in " + o.text : "Sleep timer off", "timer") })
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
    Line {
        enabled: Settings.values["screensaver.enabled"] === true
        icon: "cloud-sun"
        title: "Weather"
        description: "From Open-Meteo.com, which receives the town's position"
        value: page.place.length === 3 ? page.place[0] : "Off"
        onActivated: if (page.place.length !== 3) page.findTown(); else App.choose("Weather", [{text: "Choose another town"}, {text: "Off", off: true}], -1, (i, o) => { if (o) { if (o.off) Settings.set("weather.place", []); else page.findTown() } })
    }
    Line {
        visible: page.place.length === 3
        enabled: Settings.values["screensaver.enabled"] === true
        icon: "thermometer"
        kind: "toggle"
        title: "Show Fahrenheit"
        checked: Settings.values["weather.fahrenheit"] === true
        onToggled: next => Settings.set("weather.fahrenheit", next)
    }
    Heading { text: "Now" }
    Line { icon: "moon-stars"; kind: "plain"; title: "Sleep"; onActivated: App.power.call("Sleep", [], App.report) }
    Line { icon: "arrow-clockwise"; kind: "plain"; title: "Restart"; onActivated: App.ask("Restart the TV?", "", [{text: "Restart", go: true}, {text: "Cancel"}], (i, o) => { if (o && o.go) App.power.call("Restart", [], App.report) }) }
    Line { icon: "power"; kind: "plain"; title: "Turn off"; onActivated: App.ask("Turn off the TV?", "", [{text: "Turn off", go: true}, {text: "Cancel"}], (i, o) => { if (o && o.go) App.power.call("PowerOff", [], App.report) }) }
}
