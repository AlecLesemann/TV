import QtQuick
import TV.System

// The weather for the town chosen in Settings, from Open-Meteo: no account or key, free for non-commercial use.
// Asks only while `active`, at most every half hour. `text` is empty when there is nothing recent to show.
Item {
    id: root
    property bool active: false
    property string text: ""
    property string icon: "cloud"
    readonly property var place: Settings.values["weather.place"] || []      // [name, latitude, longitude]
    readonly property bool fahrenheit: Settings.values["weather.fahrenheit"] === true
    readonly property string wanted: place.length === 3 ? JSON.stringify([place, fahrenheit]) : ""
    property string _shown: ""
    property double _at: 0
    // Tests point this at a stand-in.
    readonly property string api: (Application.arguments.find(a => a.startsWith("--weather-api=")) || "=https://api.open-meteo.com").replace(/^[^=]*=/, "")

    onActiveChanged: if (active) refresh()
    onWantedChanged: if (active) refresh()
    Timer { interval: 300000; repeat: true; running: root.active; onTriggered: root.refresh() }

    function refresh() {
        const age = Date.now() - _at
        if (wanted !== _shown || age > 2 * 3600000) text = ""
        if (!wanted || (wanted === _shown && age < 1800000)) return
        const asked = wanted, name = String(place[0]), x = new XMLHttpRequest()
        x.onreadystatechange = () => {
            if (x.readyState !== XMLHttpRequest.DONE || asked !== root.wanted || x.status !== 200) return
            try { root._read(name, JSON.parse(x.responseText)) } catch (e) { console.warn("weather: " + e); return }
            root._shown = asked
            root._at = Date.now()
        }
        x.open("GET", api + "/v1/forecast?latitude=" + Number(place[1]) + "&longitude=" + Number(place[2])
               + "&current=temperature_2m,weather_code,is_day&daily=temperature_2m_max,temperature_2m_min&forecast_days=1&timezone=auto"
               + (fahrenheit ? "&temperature_unit=fahrenheit" : ""))
        x.send()
    }
    function _read(name, r) {
        const t = n => { if (typeof n !== "number") throw "no temperature"; return Math.round(n) + "°" }
        const [words, day, night] = describe(r.current.weather_code)
        icon = r.current.is_day === 0 ? night || day : day
        text = name + "  " + t(r.current.temperature_2m) + (words ? "  " + words : "")
             + "  (" + t(r.daily.temperature_2m_min[0]) + " to " + t(r.daily.temperature_2m_max[0]) + ")"
    }
    // WMO weather codes, as Open-Meteo documents them: words, icon, icon at night.
    function describe(code) {
        return code === 0 ? ["Clear", "sun", "moon"] : code === 1 ? ["Mostly clear", "sun", "moon"] : code === 2 ? ["Partly cloudy", "cloud-sun", "cloud-moon"]
             : code === 3 ? ["Cloudy", "cloud"] : code === 45 || code === 48 ? ["Fog", "cloud-fog"] : code >= 51 && code <= 57 ? ["Drizzle", "cloud-rain"]
             : (code >= 61 && code <= 67) ? ["Rain", "cloud-rain"] : (code >= 71 && code <= 77) || code === 85 || code === 86 ? ["Snow", "cloud-snow"]
             : code >= 80 && code <= 82 ? ["Showers", "cloud-rain"] : code >= 95 ? ["Thunderstorm", "cloud-lightning"] : ["", "cloud"]
    }
}
