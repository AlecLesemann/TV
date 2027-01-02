pragma Singleton
import QtQuick
import TV.System

// Services and dialogs shared by all pages. Main.qml sets `host`.
QtObject {
    id: app
    property var host: null
    property var stack: null
    property bool framing: false            // show the edges of the picture

    property DBusService audio: DBusService { service: "Audio1" }
    property DBusService network: DBusService { service: "Network1" }
    property DBusService bluetooth: DBusService { service: "Bluetooth1" }
    property DBusService display: DBusService { service: "Display1" }
    property DBusService input: DBusService { service: "Input1" }
    property DBusService power: DBusService { service: "Power1" }
    property DBusService remote: DBusService { service: "Remote1" }
    property DBusService media: DBusService { service: "Media1" }
    property DBusService storage: DBusService { service: "Storage1" }
    property DBusService system: DBusService { service: "System1" }
    property DBusService apps: DBusService { service: "Apps1" }
    property DBusService update: DBusService { service: "Update1" }
    property DBusService shell: DBusService { service: "Shell1" }
    property DBusService profileService: DBusService {
        service: "Profiles1"
        onAvailableChanged: if (available) app.loadProfiles()
        onSignalReceived: app.loadProfiles()
    }
    property var profiles: []
    property bool profilesLoaded: false
    readonly property string activeId: profileService.props.Active || ""
    readonly property var profile: profiles.find(p => p.id === activeId) || null
    // Without an adult's PIN there is nothing to ask for.
    readonly property bool canLock: profiles.some(p => !p.kids && p.has_pin)

    function loadProfiles() {
        profileService.json("List", [], (list, error) => { if (!error) { profiles = list; profilesLoaded = true } })
    }
    function setting(key) { return Settings.values[key] }
    function choose(title, options, current, callback, message) { host.choose(title, options, current, callback, message) }
    function ask(title, message, options, callback) { host.ask(title, message, options, callback) }
    function edit(title, value, options, callback) { host.edit(title, value, options, callback) }
    // check(pin, finish): call finish(true) or finish(false, "message")
    function pin(title, message, check, cancelled) { host.pin(title, message, check, cancelled) }
    function askAdult(callback, cancelled) {
        if (!canLock) { callback(); return }
        pin("Enter a grown-up's PIN", "", (value, finish) => {
            profileService.call("CheckPin", ["", value], (ok, error) => {
                finish(ok === true, error ? error.message : "Wrong PIN")
                if (ok === true) callback()
            })
        }, cancelled)
    }
    // Hours of the day, for spans such as quiet hours.
    function hour(h) { return Clock.h24 ? h + ":00" : (h % 12 || 12) + (h < 12 ? " AM" : " PM") }
    function pickHour(title, now, then) { choose(title, Array.from({length: 24}, (x, h) => ({text: hour(h), h: h})), now, (i, o) => { if (o) then(o.h) }) }
    function toast(message, icon) { shell.call("Toast", [message, icon ? {icon: icon} : {}]) }
    // Use as a callback when only a failure needs telling.
    function report(result, error) {
        if (error) ask("That didn't work", error.message || "Please try again.", ["OK"])
    }
    function bytes(n) {
        if (!(n >= 0)) return ""
        const units = ["bytes", "KB", "MB", "GB", "TB"]
        let i = 0
        while (n >= 1000 && i < 4) { n /= 1000; i++ }
        return (n >= 100 || i === 0 ? Math.round(n) : n.toFixed(1)) + " " + units[i]
    }
}
