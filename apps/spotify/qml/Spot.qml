pragma Singleton
import QtQuick
import TV.System
import TV.Spotify

// Spotify's Web API and the sign-in (authorization code with PKCE, so there is no client secret). Shared by all pages.
// Every item is {id, uri, kind: "track" | "album" | "artist" | "playlist" | "show" | "episode", title, subtitle, image,
// large, duration, explicit, artists: [{id, name}], album: {id, name}, count}.
QtObject {
    id: root
    readonly property string api: Store.env("TVOS_SPOTIFY_API", "https://api.spotify.com/v1")
    readonly property string accounts: Store.env("TVOS_SPOTIFY_ACCOUNTS", "https://accounts.spotify.com")
    readonly property string redirect: "http://127.0.0.1:47802/callback"
    readonly property string scope: "user-read-private playlist-read-private playlist-read-collaborative user-library-read user-library-modify user-follow-read user-top-read user-read-recently-played user-read-playback-state user-modify-playback-state"
    property var keys: ({})                // {client, player}
    property var account: ({})             // {refresh, since, name, id, image}
    property string access
    property real expires: 0
    property bool ready: false
    readonly property bool hasKeys: !!keys.client && !!keys.player
    readonly property bool signedIn: !!account.refresh
    property string signInProblem
    property int libraryRevision: 0        // goes up when something is saved or removed
    property var _cache: ({})
    property var _waiting: null            // requests that wait for a new access token
    property int _era: 0                   // goes up when the account or profile changes: older answers don't count
    readonly property var changed: ({reason: "changed", message: "The account on this TV was changed."})

    property DBusService profiles: DBusService {
        service: "Profiles1"
        onPropsChanged: if (props.Active) root.load(props.Active)
    }
    // Without the profile service, the default profile.
    property Timer fallback: Timer { interval: 1500; running: !root.ready; onTriggered: root.load("default") }

    function load(profile) {
        if (ready && Store.profile === profile) return
        Store.profile = profile
        keys = Store.read("keys")
        account = Store.read("account")
        _reset()
        _prepare()
        ready = true
    }
    function _reset() { _era++; access = ""; expires = 0; _cache = {}; _waiting = null }
    function setKeys(client, player) {
        client = String(client || keys.client || "").trim(); player = String(player || "").trim()
        if (!/^[0-9a-zA-Z]{32}$/.test(client)) return "That is not a Spotify Client ID. It has 32 letters and digits."
        if (!/^[\x21-\x7e]{10,4000}$/.test(player)) return "That does not look like a Soloist key."
        // A client secret looks like this, and a Soloist key is not documented. So it can still be sent, a second time.
        if (/^[0-9a-f]{32}$/.test(player) && player !== _doubted) { _doubted = player; return "This looks like the client secret of your app, which does not work here. Use the key from the Soloist page. If this is that key, send it again." }
        _doubted = ""
        keys = {client: client, player: player}
        signInProblem = ""
        _prepare()
        return Store.write("keys", keys) ? "" : "The TV could not save the keys."
    }
    property string _doubted
    // Keeps the Client ID and the sign-in.
    function forgetPlayerKey() { keys = {client: keys.client}; Store.write("keys", keys) }
    function forgetKeys() { signOut(); keys = {}; Store.write("keys", {}) }

    // ---- Requests ----

    // callback(data, error): error is null or {status, reason, message}
    function http(method, url, headers, body, callback) {
        const x = new XMLHttpRequest()
        let over = false
        const finish = (d, e) => { if (!over) { over = true; patience.destroy(); _tell(callback, d, e) } }
        // XMLHttpRequest in QML has no time limit of its own.
        const patience = _timer.createObject(root)
        patience.triggered.connect(() => { finish(null, {reason: "offline", message: "Spotify did not answer."}); x.abort() })
        x.onreadystatechange = () => {
            if (x.readyState !== XMLHttpRequest.DONE) return
            if (!x.status) return finish(null, {reason: "offline", message: "Check the TV's internet connection."})
            let data = null
            try { data = JSON.parse(x.responseText || "{}") } catch (e) { }
            if (x.status < 300) return data || method !== "GET" ? finish(data || {}, null) : finish(null, {reason: "offline", message: "This network did not let the TV reach Spotify."})
            const e = data && data.error || {}
            const reason = typeof e === "string" ? e : e.reason || String(x.status)
            finish(null, {status: x.status, reason: reason, retry: Number(x.getResponseHeader("Retry-After")) || 0, message: explain(x.status, reason) || data && data.error_description || e.message || "Spotify answered with error " + x.status + "."})
        }
        x.open(method, url)
        for (const h in headers) x.setRequestHeader(h, headers[h])
        x.send(body || undefined)
    }
    property Component _timer: Component { Timer { interval: 20000; running: true } }
    // A page may be gone when its answer comes. That must not stop the others that wait for the same answer.
    function _tell(callback, ...answer) { try { if (callback) callback(...answer) } catch (e) { console.warn("spotify: " + e) } }
    function explain(status, reason) {
        if (reason === "QUOTA_EXCEEDED") return "Spotify's limit for your own app is used up for now. Try again later."
        if (status === 429) return "Spotify is getting too many requests from this TV. Try again in a minute."
        if (reason === "invalid_client") return "Spotify does not know this Client ID. Check it in the Spotify dashboard."
        if (status === 403) return "Spotify does not allow this. The account needs Premium, and only the account that made the keys can sign in, unless you add others in the Spotify dashboard."
        return ""
    }
    function form(o) { return Object.keys(o).map(k => k + "=" + encodeURIComponent(o[k])).join("&") }
    readonly property var formType: ({"Content-Type": "application/x-www-form-urlencoded"})

    function token(callback) {
        if (access && Date.now() < expires - 60000) return callback(null)
        if (!signedIn) return callback({reason: "signedOut", message: "Sign in first."})
        if (_waiting) { _waiting.push(callback); return }
        const all = [callback], era = _era
        _waiting = all
        http("POST", accounts + "/api/token", formType, form({client_id: keys.client, refresh_token: account.refresh, grant_type: "refresh_token"}), (d, e) => {
            if (era !== _era) return all.forEach(f => _tell(f, changed))
            _waiting = null
            if (d && !d.access_token) e = {reason: "offline", message: "Spotify's answer could not be read."}
            if (!e) _accept(d)
            else if (e.reason === "invalid_grant") { e.message = "Spotify ended this sign-in, as it does every 6 months. Sign in again."; _drop(); signInProblem = e.message }
            all.forEach(f => _tell(f, e))
        })
    }
    function _accept(d) {
        access = d.access_token
        expires = Date.now() + (d.expires_in || 3600) * 1000
        // Spotify may replace the refresh token each time it is used.
        if (d.refresh_token && d.refresh_token !== account.refresh) { account = Object.assign({}, account, {refresh: d.refresh_token}); Store.write("account", account) }
    }
    function request(method, path, params, body, callback) {
        const url = api + "/" + path + (Object.keys(params || {}).length ? "?" + form(params) : ""), era = _era
        const ask = tries => token(problem => {
            if (problem) return _tell(callback, null, problem)
            const used = access
            http(method, url, Object.assign({Authorization: "Bearer " + used}, body ? {"Content-Type": "application/json"} : {}), body ? JSON.stringify(body) : "", (d, e) => {
                if (era !== _era) return _tell(callback, null, changed)
                if (e && e.status === 401 && !tries) { if (access === used) access = ""; return ask(1) }        // it ended early
                if (e && e.status === 429 && e.reason !== "QUOTA_EXCEEDED" && e.retry <= 5 && tries < 2) { const t = _timer.createObject(root, {interval: 1000 * (e.retry || 1)}); t.triggered.connect(() => { t.destroy(); ask(tries + 1) }); return }
                _tell(callback, d, e)
            })
        })
        ask(0)
    }
    // `minutes`: an answer this old is good enough.
    function get(path, params, minutes, callback) {
        const key = path + "?" + form(params), old = _cache[key]
        if (old && Date.now() - old.at < minutes * 60000) return _tell(callback, old.data, null)
        request("GET", path, params, null, (d, e) => {
            if (d && minutes) {
                _cache[key] = {at: Date.now(), data: d}
                const all = Object.keys(_cache)
                if (all.length > 200) all.sort((a, b) => _cache[a].at - _cache[b].at).slice(0, 80).forEach(k => delete _cache[k])
            } else if (old && e && (e.reason === "offline" || e.status >= 500 || e.status === 429)) { d = old.data; e = null } // an old answer beats none
            callback(d, e)
        })
    }

    // ---- Sign-in, finished on a phone or computer: see SetupPage ----

    property string authorizeUrl
    property string _verifier
    property string _state
    function _prepare() {
        _verifier = Store.random(); _state = Store.random()
        authorizeUrl = !keys.client ? "" : accounts + "/authorize?" + form({client_id: keys.client, response_type: "code", redirect_uri: redirect, state: _state, scope: scope, code_challenge_method: "S256", code_challenge: Store.challenge(_verifier)})
    }
    function finishSignIn(address) {
        const q = {}
        for (const part of (String(address).split("?")[1] || "").split("#")[0].trim().split("&")) { const at = part.indexOf("="); if (at > 0) q[part.slice(0, at)] = decodeURIComponent(part.slice(at + 1)) }
        if (q.error) { signInProblem = q.error === "access_denied" ? "The sign-in was cancelled. Try again." : "Spotify said: " + q.error; return }
        if (!q.code) { signInProblem = "That is not the right address. It starts with " + redirect + "?code="; return }
        if (q.state !== _state) { signInProblem = "That address is from an older attempt. Press “Sign in with Spotify” again."; return }
        signInProblem = ""
        const era = _era
        http("POST", accounts + "/api/token", formType, form({grant_type: "authorization_code", code: q.code, redirect_uri: redirect, client_id: keys.client, code_verifier: _verifier}), (d, e) => {
            if (era !== _era) return
            _prepare()                     // a code and its verifier work only once
            if (e || !d.access_token || !d.refresh_token) { signInProblem = e ? (e.reason === "invalid_grant" ? "That address was already used or is too old. Press “Sign in with Spotify” again." : e.message) : "Spotify's answer could not be read."; return }
            _reset()
            account = {refresh: d.refresh_token, since: Date.now(), name: ""}
            _accept(d)
            Store.write("account", account)
            get("me", {}, 0, me => {
                if (!me) return
                account = Object.assign({}, account, {name: me.display_name || me.id, id: me.id, image: picture(me.images, 200)})
                Store.write("account", account)
            })
        })
    }
    function signOut() { _drop(); signInProblem = "" }
    function _drop() { _reset(); account = {}; Store.write("account", {}); _prepare() }

    // ---- From Spotify's answers to items ----

    // The smallest picture that is at least `size` wide. Pictures come largest first, sometimes without a size.
    function picture(images, size) {
        const v = images || []
        let best = v[0]
        for (const i of v) if (i.width >= size) best = i
        return best ? best.url : ""
    }
    function item(o) {
        if (!o || !o.uri) return null
        const images = o.images || o.album && o.album.images || o.show && o.show.images
        const names = (o.artists || []).map(a => a.name).join(", ")
        const r = {id: o.id || o.uri, uri: o.uri, kind: o.type, title: o.name || "", image: picture(images, 280), large: picture(images, 600), duration: o.duration_ms || 0, explicit: o.explicit === true,
                   artists: (o.artists || []).map(a => ({id: a.id, name: a.name})), album: o.album ? {id: o.album.id, uri: o.album.uri, name: o.album.name} : null, count: 0, overview: o.description || ""}
        if (o.type === "track") r.subtitle = names
        else if (o.type === "album") { r.subtitle = names; r.year = (o.release_date || "").slice(0, 4); r.count = o.total_tracks || 0 }
        else if (o.type === "playlist") { r.subtitle = o.owner && o.owner.display_name ? "By " + o.owner.display_name : "Playlist"; r.count = (o.items || o.tracks || {}).total || 0 }
        else if (o.type === "episode") r.subtitle = o.show ? o.show.name : o.release_date || ""
        else r.subtitle = o.type === "artist" ? "Artist" : o.publisher || "Podcast"
        return r
    }
    function items(list) { return (list || []).map(item).filter(Boolean) }
    function _list(path, params, minutes, pick, callback) { get(path, params, minutes, (d, e) => callback(d ? items(pick(d)) : [], e, d)) }

    readonly property var likedSongs: ({id: "liked", uri: "", kind: "liked", title: "Liked Songs", subtitle: "Every song you liked", image: "", large: "", artists: []})

    function recent(callback) {
        get("me/player/recently-played", {limit: 50}, 1, (d, e) => {
            const seen = {}, found = []
            for (const p of d && d.items || []) { const a = item(p.track && p.track.album); if (a && !seen[a.uri]) { seen[a.uri] = true; found.push(a) } }
            callback(found.slice(0, 20), e)
        })
    }
    function topTracks(callback) { _list("me/top/tracks", {limit: 20, time_range: "short_term"}, 60, d => d.items, callback) }
    function topArtists(callback) { _list("me/top/artists", {limit: 20, time_range: "medium_term"}, 60, d => d.items, callback) }
    // callback(items, error, whether there is more)
    function library(kind, offset, callback) {
        if (kind === "artists") return get("me/following", Object.assign({type: "artist", limit: 50}, offset ? {after: offset} : {}), 5, (d, e) => { const v = items(d && d.artists && d.artists.items); callback(v, e, !!(d && d.artists && d.artists.next), v.length ? v[v.length - 1].id : 0) })
        get(({playlists: "me/playlists", albums: "me/albums", shows: "me/shows"})[kind], {limit: 50, offset: offset}, 5, (d, e) => {
            const v = d && d.items || []
            callback(items(v.map(x => x && (x.album || x.show) || x)), e, !!(d && d.next), offset + v.length)
        })
    }
    // What is inside an album, playlist, show, or Liked Songs: callback(tracks, error, total)
    function tracks(of, offset, callback) {
        const path = ({album: "albums/" + of.id + "/tracks", playlist: "playlists/" + of.id + "/items", show: "shows/" + of.id + "/episodes", liked: "me/tracks"})[of.kind]
        get(path, {limit: 50, offset: offset}, of.kind === "liked" ? 1 : 5, (d, e) => {
            const raw = d && d.items || []
            // Tracks of an album come without its picture and name.
            const v = raw.map(x => item(x && (x.item || x.track) || x)).filter(Boolean)
            if (of.kind === "album" || of.kind === "show") for (const t of v) { if (!t.image) { t.image = of.image; t.large = of.large } if (!t.album) t.album = {id: of.id, uri: of.uri, name: of.title} }
            callback(v, e, d ? d.total || 0 : 0, offset + raw.length)
        })
    }
    function albumsOf(artist, groups, callback) { _list("artists/" + artist.id + "/albums", {include_groups: groups, limit: 20}, 60, d => d.items, callback) }
    // The API no longer has an artist's popular songs; a search for the name comes close.
    function songsOf(artist, callback) { _list("search", {q: "artist:\"" + artist.title + "\"", type: "track", limit: 10}, 60, d => d.tracks && d.tracks.items, (v, e) => callback(v.filter(t => t.artists.some(a => a.id === artist.id)), e)) }
    function one(kind, id, callback) { get(kind + "s/" + id, {}, 60, (d, e) => callback(item(d), e)) }
    function search(text, callback) {
        get("search", {q: text, type: "track,artist,album,playlist,show", limit: 10}, 30, (d, e) => {
            const rows = []
            for (const [k, title] of [["tracks", "Songs"], ["artists", "Artists"], ["albums", "Albums"], ["playlists", "Playlists"], ["shows", "Podcasts"]]) { const v = items(d && d[k] && d[k].items); if (v.length) rows.push({id: k, title: title, items: v}) }
            callback(rows, e)
        })
    }
    function isSaved(uri, callback) { request("GET", "me/library/contains", {uris: uri}, null, (d, e) => callback(!!(d && d[0]), e)) }
    function save(uri, on, callback) { request(on ? "PUT" : "DELETE", "me/library", {uris: uri}, null, (d, e) => { if (!e) { _cache = {}; libraryRevision++ } callback(e) }) }

    function clock(ms) {
        const s = Math.max(0, Math.floor(ms / 1000)), two = n => String(n).padStart(2, "0"), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60
        return (h ? h + ":" + two(m) : m) + ":" + two(s % 60)
    }
}
