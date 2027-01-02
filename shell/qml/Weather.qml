pragma Singleton
import QtQuick
import TV.System

// The weather for the town chosen in Settings, from Open-Meteo: no account or key, free for non-commercial use.
// Asks only while `active`, at most every half hour. `text` is empty when there is nothing recent to show.
QtObject {
    id: root
    readonly property bool active: Tv.foreground === "" || Tv.idle      // while the home screen or the screensaver shows it
    property string text: ""
    property string icon: "cloud"
    property string now: ""                  // the temperature alone
    property string words: ""
    property var days: []                    // [{day, icon, words, low, high, rain}] from today on
    property var sun: null                   // {rise, set} as "HH:MM"
    readonly property var place: Settings.values["weather.place"] || []      // [name, latitude, longitude]
    readonly property bool fahrenheit: Settings.values["weather.fahrenheit"] === true
    readonly property string wanted: place.length === 3 ? JSON.stringify([place, fahrenheit]) : ""
    property string _shown: ""
    property double _at: 0
    // Tests point this at a stand-in.
    readonly property string api: (Application.arguments.find(a => a.startsWith("--weather-api=")) || "=https://api.open-meteo.com").replace(/^[^=]*=/, "")

    onActiveChanged: if (active) refresh()
    onWantedChanged: if (active) refresh()
    property Timer timer: Timer { interval: 300000; repeat: true; running: root.active; onTriggered: root.refresh() }

    function refresh() {
        const age = Date.now() - _at
        if (wanted !== _shown || age > 2 * 3600000) { text = now = ""; days = []; sun = null }
        if (!wanted || (wanted === _shown && age < 1800000)) return
        const asked = wanted, name = String(place[0]), x = new XMLHttpRequest()
        x.onreadystatechange = () => {
            if (x.readyState !== XMLHttpRequest.DONE || asked !== root.wanted || x.status !== 200) return
            try { root._read(name, JSON.parse(x.responseText)) } catch (e) { console.warn("weather: " + e); return }
            root._shown = asked
            root._at = Date.now()
        }
        x.open("GET", api + "/v1/forecast?latitude=" + Number(place[1]) + "&longitude=" + Number(place[2])
               + "&current=temperature_2m,weather_code,is_day&daily=temperature_2m_max,temperature_2m_min,weather_code,precipitation_probability_max,sunrise,sunset&forecast_days=6&timezone=auto"
               + (fahrenheit ? "&temperature_unit=fahrenheit" : ""))
        x.send()
    }
    function _read(name, r) {
        const t = n => { if (typeof n !== "number") throw "no temperature"; return Math.round(n) + "°" }
        const [words, day, night] = describe(r.current.weather_code)
        root.now = t(r.current.temperature_2m)
        root.words = words
        icon = r.current.is_day === 0 ? night || day : day
        text = name + "  " + t(r.current.temperature_2m) + (words ? "  " + words : "")
             + "  (" + t(r.daily.temperature_2m_min[0]) + " to " + t(r.daily.temperature_2m_max[0]) + ")"
        _later(r.daily)
    }
    function _later(daily) {
        const at = (list, i) => (daily[list] || [])[i]
        days = (daily.time || []).map((d, i) => {
            const [words, icon] = describe(at("weather_code", i)), p = d.split("-")
            return {day: i === 0 ? "Today" : Qt.formatDate(new Date(p[0], p[1] - 1, p[2]), "dddd"), icon: icon, words: words, rain: at("precipitation_probability_max", i),
                    low: Math.round(at("temperature_2m_min", i)) + "°", high: Math.round(at("temperature_2m_max", i)) + "°"}
        })
        const time = v => String(v || "").split("T")[1] || ""
        sun = at("sunrise", 0) ? {rise: time(at("sunrise", 0)), set: time(at("sunset", 0))} : null
    }
    // WMO weather codes, as Open-Meteo documents them: words, icon, icon at night.
    function describe(code) {
        return code === 0 ? ["Clear", "sun", "moon"] : code === 1 ? ["Mostly clear", "sun", "moon"] : code === 2 ? ["Partly cloudy", "cloud-sun", "cloud-moon"]
             : code === 3 ? ["Cloudy", "cloud"] : code === 45 || code === 48 ? ["Fog", "cloud-fog"] : code >= 51 && code <= 57 ? ["Drizzle", "cloud-rain"]
             : (code >= 61 && code <= 67) ? ["Rain", "cloud-rain"] : (code >= 71 && code <= 77) || code === 85 || code === 86 ? ["Snow", "cloud-snow"]
             : code >= 80 && code <= 82 ? ["Showers", "cloud-rain"] : code >= 95 ? ["Thunderstorm", "cloud-lightning"] : ["", "cloud"]
    }
}
