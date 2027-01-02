import QtQuick
import TV.UI

// Stations from radio-browser.info, a free directory that its listeners keep.
ListTool {
    id: page
    title: "Radio"
    subtitle: App.playing ? "Playing " + App.playing + ". It goes on while you use other apps." : "Free stations from all over the world"
    property var found: []
    property string heading: "Popular"
    property string query: ""
    property int server: 0
    property bool failed: false
    property var current: null
    readonly property var mine: App.value("stations")
    readonly property var countries: [["Canada", "CA"], ["United States", "US"], ["United Kingdom", "GB"], ["Ireland", "IE"], ["Australia", "AU"], ["New Zealand", "NZ"], ["France", "FR"], ["Germany", "DE"], ["Netherlands", "NL"], ["Belgium", "BE"], ["Switzerland", "CH"], ["Austria", "AT"], ["Italy", "IT"], ["Spain", "ES"], ["Portugal", "PT"], ["Poland", "PL"], ["Sweden", "SE"], ["Norway", "NO"], ["Denmark", "DK"], ["Finland", "FI"], ["Greece", "GR"], ["Ukraine", "UA"], ["Türkiye", "TR"], ["India", "IN"], ["Philippines", "PH"], ["Japan", "JP"], ["South Korea", "KR"], ["Brazil", "BR"], ["Mexico", "MX"], ["Argentina", "AR"]]
    function look(title, what) {
        heading = title; query = what; busy = true; failed = false
        const asked = what
        App.fetch("https://" + ["de1", "fi1"][server] + ".api.radio-browser.info/json/stations/search?limit=40&hidebroken=true&order=clickcount&reverse=true" + what, (text, bad) => {
            if (asked !== query) return
            let list = null
            try { list = JSON.parse(text) } catch (e) {}
            if (!list && server === 0) { server = 1; look(title, what); return }
            busy = false; failed = !list
            const seen = {}
            found = (list || []).filter(s => s.name && s.url_resolved && !seen[s.name.trim()] && (seen[s.name.trim()] = true)).map(s => ({name: s.name.trim(), url: s.url_resolved, id: s.stationuuid, about: [s.country, (s.tags || "").split(",").slice(0, 3).join(", "), s.bitrate ? s.bitrate + " kbit/s" : ""].filter(Boolean).join("  ·  ")}))
        })
    }
    function play(s) {
        if (App.playing === s.name) { App.play("stop", "", ""); current = null; return }
        current = s
        App.play("station", s.name, s.url)
        // Tells the directory that somebody listens, which is how it ranks stations.
        if (s.id) App.fetch("https://" + ["de1", "fi1"][server] + ".api.radio-browser.info/json/url/" + s.id, () => {})
    }
    function keep(s) { App.set("stations", mine.some(m => m[1] === s.url) ? mine.filter(m => m[1] !== s.url) : mine.concat([[s.name, s.url]])) }
    function options(s) { App.choose(s.name, [mine.some(m => m[1] === s.url) ? "Remove from my stations" : "Add to my stations"], -1, i => { if (i === 0) keep(s) }) }
    Component.onCompleted: look("Popular", "")
    Connections { target: App; function onStationFailed() { if (page.current) { page.current = null; App.ask("That station isn't on the air", "Try another one.", ["OK"]) } } }
    Line { visible: App.playing !== ""; icon: "stop"; kind: "plain"; title: "Stop"; onActivated: App.play("stop", "", "") }
    Line { visible: page.current !== null && !page.mine.some(m => m[1] === page.current.url); icon: "heart"; kind: "plain"; title: "Add " + (page.current ? page.current.name : "") + " to my stations"; onActivated: page.keep(page.current) }
    Line { icon: "magnifying-glass"; title: "Search"; description: "By name"; onActivated: App.edit("Search for a station", "", {minLength: 2, maxLength: 60, done: "Search"}, t => page.look("“" + t + "”", "&name=" + encodeURIComponent(t))) }
    Line { icon: "globe"; title: "By country"; onActivated: App.choose("Which country?", page.countries.map(c => c[0]), -1, (i, o) => { if (o) page.look(page.countries[i][0], "&countrycode=" + page.countries[i][1]) }) }
    Line { icon: "music-notes"; title: "By music"; onActivated: { const all = ["Pop", "Rock", "Jazz", "Classical", "Country", "Hip hop", "Electronic", "Oldies", "80s", "Chillout", "Ambient", "Lofi", "News", "Talk"]; App.choose("What kind?", all, -1, (i, o) => { if (o) page.look(all[i], "&tag=" + encodeURIComponent(all[i].toLowerCase())) }) } }
    Heading { text: page.mine.length ? "My stations" : "" }
    Repeater { model: page.mine; Station { required property var modelData; station: ({name: modelData[0], url: modelData[1], about: ""}) } }
    Heading { text: page.heading }
    Heading { note: true; text: page.failed ? "The list of stations didn't answer. Try again in a moment." : !page.busy && !page.found.length ? "Nothing found." : "" }
    Repeater { model: page.found; Station { required property var modelData; station: modelData } }
    component Station: Line {
        property var station: ({})
        readonly property bool on: App.playing !== "" && App.playing === station.name
        icon: on ? "speaker-high" : "radio"
        kind: "plain"
        title: station.name || ""
        description: station.about || ""
        hasMenu: true
        onActivated: page.play(station)
        onMenuRequested: page.options(station)
    }
}
