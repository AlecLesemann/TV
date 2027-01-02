import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Picture"
    property var outputs: []
    readonly property var out: outputs.length ? outputs[0] : null
    readonly property string preferred: Settings.values["display.preferred_mode"] || "auto"
    property int secondsLeft: 0

    function load() { App.display.json("List", [], (l, e) => { if (!e) outputs = l }) }
    function size(m) {
        const names = {2160: "4K", 1440: "1440p", 1080: "1080p", 720: "720p"}
        return names[m.height] && Math.abs(m.width / m.height - 16 / 9) < 0.02 ? names[m.height] : m.width + " × " + m.height
    }
    function label(m) { return m ? size(m) + ", " + Math.round(m.refresh * 100) / 100 + " Hz" : "" }
    function pick() {
        const modes = out.modes.filter(m => m.height >= 720).sort((a, b) => b.width * b.height - a.width * a.height || b.refresh - a.refresh)
        const options = [{text: "Automatic", description: "The best smooth picture this screen offers"}].concat(modes.map(m => ({text: label(m), mode: m})))
        const now = preferred === "auto" ? 0 : options.findIndex(o => o.mode && label(o.mode) === label(out.current))
        App.choose("Resolution", options, now, (i, o) => {
            if (!o) return
            if (!o.mode) { Settings.set("display.preferred_mode", "auto"); return }
            App.display.call("SetMode", [out.name, o.mode.width, o.mode.height, o.mode.refresh, 15], (r, e) => {
                if (e) { App.report(r, e); return }
                secondsLeft = 15
                countdown.restart()
                App.ask("Keep this picture?", "", [{text: "Keep it", keep: true}, {text: "Go back"}], (i, o) => {
                    countdown.stop()
                    if (secondsLeft > 0) App.display.call(o && o.keep ? "Confirm" : "Revert", [], App.report)
                })
                App.host.dialog.message = "Going back in 15 seconds."
            })
        })
    }
    Timer {
        id: countdown
        interval: 1000
        repeat: true
        onTriggered: {
            page.secondsLeft--
            App.host.dialog.message = "Going back in " + page.secondsLeft + " seconds."
            if (page.secondsLeft <= 0) { stop(); App.host.dialog.close() }
        }
    }
    Component.onCompleted: load()
    Component.onDestruction: App.framing = false
    Connections {
        target: App.display
        function onAvailableChanged() { page.load() }
        function onSignalReceived() { page.load() }
    }

    Line {
        icon: "monitor"
        title: "Resolution"
        enabled: page.out !== null && page.out.modes.length > 0
        value: (page.preferred === "auto" ? "Automatic: " : "") + page.label(page.out ? page.out.current : null)
        onActivated: page.pick()
    }
    Line {
        icon: "frame-corners"
        kind: "slider"
        title: "Picture size"
        description: "If the orange border is cut off, make the picture smaller. Apps fill the whole screen; for those, use your TV's own “Just scan” or “Screen fit”."
        from: 0; to: 10; step: 1
        number: Settings.values["display.overscan_percent"] || 0
        onMoved: next => Settings.set("display.overscan_percent", next)
        onFocusedChanged: App.framing = focused
    }
    Heading { text: page.out ? "Connected screen" : "" }
    Line {
        visible: page.out !== null
        kind: "info"
        icon: "television"
        title: page.out ? [page.out.make, page.out.model].filter(x => x && x !== "Unknown").join(" ") || "Screen" : ""
        value: page.out ? page.out.name : ""
    }
    Heading { note: true; text: "Older DisplayPort to HDMI adapters show 4K at only 30 pictures a second. Automatic then uses 1080p at 60, which looks smoother." }
    Heading { text: "Easy on the eyes" }
    Line { icon: "sun-horizon"; kind: "toggle"; title: "Night light"; description: "Warmer colours, from " + App.hour(Settings.values["comfort.night_from"]) + " until " + App.hour(Settings.values["comfort.night_until"]); checked: Settings.values["comfort.night_light"] === true; onToggled: next => Settings.set("comfort.night_light", next) }
    Line { visible: Settings.values["comfort.night_light"] === true; icon: "thermometer-hot"; kind: "slider"; title: "Warmth"; from: 10; to: 100; step: 10; number: Settings.values["comfort.night_strength"]; onMoved: next => Settings.set("comfort.night_strength", next) }
    Line { visible: Settings.values["comfort.night_light"] === true; icon: "clock"; title: "Starts"; value: App.hour(Settings.values["comfort.night_from"]); onActivated: App.pickHour("Night light starts", Settings.values["comfort.night_from"], h => Settings.set("comfort.night_from", h)) }
    Line { visible: Settings.values["comfort.night_light"] === true; icon: "clock"; title: "Ends"; value: App.hour(Settings.values["comfort.night_until"]); onActivated: App.pickHour("Night light ends", Settings.values["comfort.night_until"], h => Settings.set("comfort.night_until", h)) }
    Line { icon: "circle-half"; kind: "slider"; title: "Dim the picture"; description: "Darker than the screen's own setting allows. Also in Quick settings."; from: 0; to: 80; step: 10; number: Settings.values["comfort.dim"]; onMoved: next => Settings.set("comfort.dim", next) }
}
