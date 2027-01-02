import QtQuick
import TV.System

// Asks for a town and looks up where it is, for the weather.
Item {
    id: root
    property bool busy: false
    // Tests point this at a stand-in.
    readonly property string weatherApi: (Application.arguments.find(a => a.startsWith("--weather-api=")) || "=https://geocoding-api.open-meteo.com").replace(/^[^=]*=/, "")
    function find() {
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
}
