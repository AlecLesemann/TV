pragma Singleton
import QtQuick
import TV.System

// What the tools share: questions, text entry, the web, and words for times.
QtObject {
    id: app
    property Item host: null
    property Item stack: null
    property string playing: ""             // the station, and
    property string noise: ""               // the sleep sound that is on
    signal play(string kind, string name, string what)      // station, noise or stop
    signal stationFailed()
    property DBusService shell: DBusService { service: "Shell1" }
    property DBusService remote: DBusService { service: "Remote1" }
    property DBusService power: DBusService { service: "Power1" }
    // Tests send every request to a stand-in.
    readonly property string web: (Application.arguments.find(a => a.startsWith("--web=")) || "").slice(6)
    function choose(title, options, current, callback, message) { host.choose(title, options, current, callback, message) }
    function ask(title, message, options, callback) { host.ask(title, message, options, callback) }
    function edit(title, value, options, callback) { host.edit(title, value, options, callback) }
    function pickTime(title, h, m, callback) { host.pickTime(title, h, m, false, callback) }
    function pickLength(title, h, m, callback) { host.pickTime(title, h, m, true, callback) }
    function toast(message, icon) { shell.call("Toast", [message, icon ? {icon: icon} : {}]) }
    function report(result, error) { if (error) ask("That didn't work", error.message || "Please try again.", ["OK"]) }
    function value(key) { return Settings.values["tools." + key] }
    function set(key, v) { Settings.set("tools." + key, v) }
    // then(text, failed)
    function fetch(url, then) {
        const x = new XMLHttpRequest()
        x.onreadystatechange = () => { if (x.readyState === XMLHttpRequest.DONE) then(x.status === 200 ? x.responseText : "", x.status !== 200, x.status) }
        x.open("GET", web ? web + "/" + url : url)
        x.send()
        return x
    }
    function qr(text, then) { remote.json("QrCode", [text], (rows, e) => then(e ? [] : rows)) }
    function day(ms) {
        const d = new Date(ms), n = Clock.now, days = Math.round((new Date(d.getFullYear(), d.getMonth(), d.getDate()) - new Date(n.getFullYear(), n.getMonth(), n.getDate())) / 86400000)
        return days === 0 ? "Today" : days === 1 ? "Tomorrow" : days > 1 && days < 7 ? Qt.locale("en_US").dayName(d.getDay()) : Qt.locale("en_US").toString(d, "ddd, MMM d")
    }
    function when(ms) { return day(ms) + " at " + Clock.format(new Date(ms)) }
    function repeats(days) {
        if (!days || !days.length) return ""
        const s = days.slice().sort().join("")
        return s === "0123456" ? "Every day" : s === "12345" ? "Weekdays" : s === "06" ? "Weekends" : days.slice().sort().map(d => Qt.locale("en_US").dayName(d, days.length > 1 ? Locale.ShortFormat : Locale.LongFormat)).join(", ")
    }
}
