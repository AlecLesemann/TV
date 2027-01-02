pragma Singleton
import QtQuick
import TV.System
import TV.Stream
import "services.js" as Services

// What a service has to offer, without any access to the service itself: none of them gives its catalogue to others.
// Series come from TVmaze (free, no key). Films come from TMDB if the viewer has given a key.
// An item is {id, kind: "series" | "film" | "find", title, image, genres, year, rating, text, url, weight, aired}.
QtObject {
    id: root
    readonly property var me: Services.all[Application.arguments[1]] || Services.all.netflix
    readonly property string maze: Store.env("TVOS_TVMAZE_API", "https://api.tvmaze.com")
    readonly property string tmdb: Store.env("TVOS_TMDB_API", "https://api.themoviedb.org/3")
    readonly property string pictures: Store.env("TVOS_TMDB_IMAGES", "https://image.tmdb.org/t/p")
    readonly property string region: (Qt.locale().name.split("_")[1] || "US").slice(0, 2)
    readonly property string day: Qt.formatDate(new Date(), "yyyy-MM-dd")

    property bool ready: false
    property bool loading: false           // the first answers are still on their way
    property string problem
    property var saved: []                 // newest first
    property var opened: []
    property bool told: false              // what opening a title does
    property string key                    // TMDB
    property int revision: 0               // goes up when `shows` has grown
    property var shows: ({})               // TVmaze id -> item, with `channel`; all four services
    property var _days: ({})               // date -> when the schedule of that day was read
    property var _names: ({})              // name -> when it was looked up
    property var films: null               // rows

    property DBusService profiles: DBusService { service: "Profiles1"; onPropsChanged: if (props.Active) root.load(props.Active) }
    property Timer fallback: Timer { interval: 1500; running: !root.ready; onTriggered: root.load("default") }

    function load(profile) {
        if (ready && Store.profile === profile) return
        Store.profile = profile
        Store.service = me.id
        const mine = Store.read("titles")
        saved = mine.saved || []; opened = mine.opened || []; told = mine.told === true
        if (ready) return
        key = Store.read("shared-tmdb").key || ""
        const all = Store.read("shared-series")
        shows = all.shows || {}; _days = all.days || {}; _names = all.names || {}
        ready = true
        refresh()
    }
    function _keep() { Store.write("titles", {saved: saved, opened: opened, told: told}) }
    function isSaved(item) { return saved.some(s => s.id === item.id) }
    function toggleSaved(item) { saved = isSaved(item) ? saved.filter(s => s.id !== item.id) : [item].concat(saved).slice(0, 200); _keep() }
    function remember(item) { opened = [item].concat(opened.filter(o => o.id !== item.id)).slice(0, 30); _keep() }
    function forget(item) { opened = opened.filter(o => o.id !== item.id); _keep() }
    function forgetAll() { opened = []; _keep() }
    function setTold() { told = true; _keep() }

    // ---- TVmaze: at least 20 requests in 10 seconds are allowed ----

    property var _queue: []
    property var _sent: []
    property real _wait: 0                 // until when TVmaze wants no more requests
    property Timer _pace: Timer { onTriggered: root._next() }
    function ask(path, callback, first) { if (first) _queue.unshift([path, callback, 0, true]); else _queue.push([path, callback, 0, false]); _next() }
    function _next() {
        const t = Date.now()
        _sent = _sent.filter(s => t - s < 10500)
        if (!_queue.length || _wait > t) return
        // A few are kept for what the viewer asks for.
        const most = _queue[0][3] ? 19 : 14
        if (_sent.length >= most) { _pace.interval = Math.max(50, 10600 - (t - _sent[_sent.length - most])); _pace.restart(); return }
        const q = _queue.shift()
        _sent.push(t)
        http(maze + q[0], (d, e) => {
            if (e && e.status === 429 && q[2] < 3) { q[2]++; _queue.unshift(q); _wait = Date.now() + 10000; _pace.interval = 10100; _pace.restart(); return }
            q[1](d, e)
        })
        _next()
    }
    property int _left: 0                  // answers still to come
    // The network was not there yet, or the TV stays on for days.
    property Timer _again: Timer { interval: root.revision >= 0 && root.some() ? 3600000 : 20000; running: root.ready; repeat: true; onTriggered: root.refresh() }
    property Component _timer: Component { Timer { interval: 15000; running: true } }
    function http(url, callback) {
        const x = new XMLHttpRequest()
        let over = false
        const finish = (d, e) => { if (over) return; over = true; patience.destroy(); callback(d, e) }
        const patience = _timer.createObject(root)
        patience.triggered.connect(() => { finish(null, {status: 0, message: "The list of titles did not answer."}); x.abort() })
        x.onreadystatechange = () => {
            if (x.readyState !== XMLHttpRequest.DONE) return
            let d = null
            try { d = JSON.parse(x.responseText) } catch (e) { }
            if (x.status >= 200 && x.status < 300 && d !== null) finish(d, null)
            else finish(null, {status: x.status, message: x.status >= 400 ? "The list of titles answered with error " + x.status + "." : "Check the TV's internet connection."})
        }
        x.open("GET", url)
        x.send()
    }
    function plain(html) { return (html || "").replace(/<[^>]*>/g, "").replace(/&nbsp;/g, " ").replace(/&quot;/g, "\"").replace(/&#0?39;/g, "'").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&").trim() }
    function series(s, aired) {
        return {id: "s" + s.id, kind: "series", title: s.name, channel: s.webChannel ? s.webChannel.id : 0, image: s.image ? s.image.medium : "", genres: (s.genres || []).concat(s.type === "Documentary" ? ["Documentary"] : s.type === "Animation" ? ["Animation"] : s.type === "Reality" ? ["Reality"] : []),
                year: (s.premiered || "").slice(0, 4), until: (s.ended || "").slice(0, 4), rating: s.rating && s.rating.average || 0, text: plain(s.summary), url: (s.officialSite || "").replace(/^http:/, "https:"), weight: s.weight || 0, minutes: s.averageRuntime || s.runtime || 0, aired: aired || ""}
    }
    function _add(s, aired) {
        if (!s || !s.webChannel || !Object.values(Services.all).some(v => v.channel === s.webChannel.id)) return
        const old = shows["s" + s.id], item = series(s, aired)
        if (old && old.aired > item.aired) item.aired = old.aired
        shows[item.id] = item
    }
    // Reads the schedule of the last two weeks, one day at a time, and looks up the known series. Later days only what is new.
    function refresh() {
        if (_left > 0) return
        const jobs = [], now = Date.now(), old = t => !t || now - t > 30 * 86400000
        for (let i = 0; i < 14; i++) {
            const d = Qt.formatDate(new Date(now - i * 86400000), "yyyy-MM-dd")
            if (!_days[d] || (i < 2 && now - _days[d] > 6 * 3600000)) jobs.push({path: "/schedule/web?country=&date=" + d, take: list => { for (const e of list) _add(e._embedded && e._embedded.show, e.airdate); _days[d] = now }})
        }
        const names = me.known.filter(n => old(_names[n])).map(n => ({path: "/singlesearch/shows?q=" + encodeURIComponent(n), missing: true, take: s => { if (s) _add(s); _names[n] = now }}))
        // The first 14 requests leave at once: a mix, so that every row has something after a moment.
        const all = jobs.slice(0, 3).concat(names.slice(0, 11), jobs.slice(3), names.slice(11))
        if (!all.length) return
        _left = all.length
        let first = Math.min(14, _left), failed = ""
        loading = !some()
        problem = ""
        for (const j of all) ask(j.path, (d, e) => {
            if (!e || (j.missing && e.status === 404)) j.take(d); else failed = e.message
            _left--; first--
            if (first === 0 || _left === 0) { loading = false; revision++; keepSeries() }
            if (_left === 0 && !some()) problem = failed || "Nothing was found."
        })
    }
    // Also when the app closes before everything was asked: the next time goes on from there.
    function keepSeries() { _trim(); if (Object.keys(shows).length) Store.write("shared-series", {shows: shows, days: _days, names: _names}) }
    function _trim() {
        const since = Qt.formatDate(new Date(Date.now() - 20 * 86400000), "yyyy-MM-dd")
        for (const d in _days) if (d < since) delete _days[d]
        for (const s of Object.values(Services.all)) Object.values(shows).filter(i => i.channel === s.channel).sort((a, b) => b.weight - a.weight).slice(400).forEach(i => delete shows[i.id])
    }
    function here() { return Object.values(shows).filter(i => i.channel === me.channel) }
    function some() { return here().length > 0 }

    // Rows for the home page.
    function rows() {
        const all = here().sort((a, b) => b.weight - a.weight || b.rating - a.rating), out = []
        const row = (id, title, items, least) => { if (items.length >= (least || 1)) out.push({id: id, title: title, items: items.slice(0, 40)}) }
        const since = Qt.formatDate(new Date(Date.now() - 14 * 86400000), "yyyy-MM-dd")
        row("opened", "Recently opened", opened)
        row("saved", "Saved on this TV", saved)
        row("popular", "Popular series", all)
        row("new", "New episodes", all.filter(i => i.aired >= since && i.aired <= day).sort((a, b) => a.aired === b.aired ? b.weight - a.weight : a.aired < b.aired ? 1 : -1))
        if (films && films.length) row("films", "Popular films", films[0].items)
        row("best", "Highest rated", all.filter(i => i.rating >= 8).sort((a, b) => b.rating - a.rating), 4)
        const genres = {}
        for (const i of all) for (const g of i.genres) if (g !== "Drama" || i.genres.length === 1) (genres[g] = genres[g] || []).push(i)
        Object.keys(genres).sort((a, b) => genres[b].length - genres[a].length).slice(0, 10).forEach(g => row("g-" + g, g, genres[g].filter((x, n, l) => l.indexOf(x) === n), 4))
        return out
    }
    function caption(i) {
        if (i.kind === "find") return i.text
        if (i.kind === "film") return [i.year, "Film"].filter(Boolean).join(" · ")
        return [i.year, i.genres[0]].filter(Boolean).join(" · ")
    }

    // ---- TMDB ----

    function _tmdb(path, query, callback) { http(tmdb + path + "?api_key=" + encodeURIComponent(key) + "&language=" + Qt.locale().name.replace("_", "-") + query, callback) }
    function film(m) {
        return {id: "m" + m.id, kind: "film", title: m.title, image: m.poster_path ? pictures + "/w342" + m.poster_path : "", back: m.backdrop_path ? pictures + "/w1280" + m.backdrop_path : "", genres: [], year: (m.release_date || "").slice(0, 4), until: "", rating: Math.round((m.vote_average || 0) * 10) / 10, text: m.overview || "", url: "", weight: m.popularity || 0, minutes: 0, aired: ""}
    }
    function setKey(k, callback) {
        http(tmdb + "/configuration?api_key=" + encodeURIComponent(k), (d, e) => {
            if (e) return callback(e.status === 401 ? "TMDB does not know this key." : "TMDB could not be asked. " + e.message)
            key = k; films = null
            Store.write("shared-tmdb", {key: k})
            callback("")
        })
    }
    function forgetKey() { key = ""; films = null; Store.write("shared-tmdb", {}) }
    function loadFilms(callback) {
        if (films) return callback("")
        const own = "&include_adult=false&watch_region=" + region + "&with_watch_monetization_types=flatrate&with_watch_providers=" + encodeURIComponent(me.providers)
        const wanted = [["popular", "Popular films", "&sort_by=popularity.desc"], ["new", "New films", "&sort_by=primary_release_date.desc&vote_count.gte=20&primary_release_date.lte=" + day]]
            .concat(Services.filmGenres.map(g => ["f-" + g[0], g[1], "&sort_by=popularity.desc&with_genres=" + g[0]]))
        const found = {}
        let left = wanted.length, failed = ""
        for (const w of wanted) _tmdb("/discover/movie", own + w[2], (d, e) => {
            if (e) failed = e.status === 401 ? "TMDB no longer accepts the key." : e.message
            else found[w[0]] = (d.results || []).map(film)
            if (--left) return
            const rows = wanted.filter(w => found[w[0]] && found[w[0]].length).map(w => ({id: w[0], title: w[1], items: found[w[0]]}))
            if (rows.length) { films = rows; revision++ }
            callback(rows.length ? "" : failed || "TMDB lists no films for " + me.name + " in this country.")
        })
    }

    // ---- Search and details ----

    // callback(items, problem). The first item always leads to the service's own search, which knows everything it has.
    function find(text, callback) {
        const own = me.search ? [{id: "find", kind: "find", title: "Search on " + me.name, text: "“" + text + "”", url: me.search(text), image: "", genres: []}] : []
        let series_ = [], films_ = [], failed = "", left = key ? 2 : 1
        const done = () => { if (--left === 0) callback(own.concat(films_.concat(series_).sort((a, b) => a.place - b.place)), failed) }
        ask("/search/shows?q=" + encodeURIComponent(text), (d, e) => {
            if (e) failed = e.message
            else series_ = d.map((r, n) => Object.assign(series(r.show), {place: n})).filter(i => i.channel === me.channel)
            done()
        }, true)
        if (!key) return
        _tmdb("/search/movie", "&include_adult=false&query=" + encodeURIComponent(text), (d, e) => {
            const some = e ? [] : (d.results || []).slice(0, 10), here = me.providers.split("|")
            let open = some.length
            if (!open) return done()
            some.forEach((m, n) => _tmdb("/movie/" + m.id + "/watch/providers", "", (p, e) => {
                const flat = p && p.results && p.results[region] && p.results[region].flatrate || []
                if (flat.some(f => here.includes(String(f.provider_id)))) films_.push(Object.assign(film(m), {place: n + 0.5}))
                if (--open === 0) done()
            }))
        })
    }
    // callback({back, cast: [{id, title, as, image}], seasons, minutes, genres})
    function details(item, callback) {
        if (item.kind === "film") {
            if (!key) return callback({back: item.back, cast: []})
            return _tmdb("/movie/" + item.id.slice(1), "&append_to_response=credits", (d, e) => callback(e ? {back: item.back, cast: []} : {
                back: item.back, minutes: d.runtime, genres: (d.genres || []).map(g => g.name),
                cast: (d.credits && d.credits.cast || []).slice(0, 15).map(c => ({id: "c" + c.id, title: c.name, as: c.character || "", image: c.profile_path ? pictures + "/w185" + c.profile_path : ""}))}))
        }
        ask("/shows/" + item.id.slice(1) + "?embed[]=cast&embed[]=seasons&embed[]=images", (d, e) => {
            if (e) return callback({back: "", cast: []})
            const more = d._embedded || {}, seen = {}, back = (more.images || []).filter(i => i.type === "background" && i.resolutions && i.resolutions.original)[0]
            callback({
                back: back ? back.resolutions.original.url : "", seasons: (more.seasons || []).filter(s => s.premiereDate && s.premiereDate <= day).length,
                cast: (more.cast || []).filter(c => !seen[c.person.id] && (seen[c.person.id] = true)).slice(0, 15).map(c => ({id: "c" + c.person.id, title: c.person.name, as: c.character ? c.character.name : "", image: c.person.image ? c.person.image.medium : ""}))})
        }, true)
    }
}
