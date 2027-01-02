pragma Singleton
import QtQuick
import TV.System
import TV.YouTube

// YouTube's Data API v3, the sign-in, and what was watched on this TV. Shared by all pages.
// Every item is {id, kind: "video" | "channel" | "playlist", title, channel, channelId, image, published, seconds, live, views}.
QtObject {
    id: root
    readonly property string api: Store.env("TVOS_YOUTUBE_API", "https://www.googleapis.com/youtube/v3")
    readonly property string oauth: Store.env("TVOS_YOUTUBE_OAUTH", "https://oauth2.googleapis.com")
    property var client: ({})              // {id, secret}, from Google Cloud
    property var account: ({})             // {refresh, name, image}
    property var history: []               // newest first, with position and duration in seconds
    property string access
    property real expires: 0
    property bool ready: false
    readonly property bool hasClient: !!client.id
    readonly property bool signedIn: !!account.refresh
    readonly property string region: (Qt.locale().name.split("_")[1] || "US").slice(0, 2)
    property var _cache: ({})
    property var _waiting: null            // requests that wait for a new access token

    property DBusService apps: DBusService { service: "Apps1" }
    property DBusService profiles: DBusService {
        service: "Profiles1"
        onPropsChanged: if (props.Active) root.load(props.Active)
    }
    // Without the profile service, the default profile.
    property Timer fallback: Timer { interval: 1500; running: !root.ready; onTriggered: root.load("default") }

    function load(profile) {
        if (ready && Store.profile === profile) return
        Store.profile = profile
        client = Store.read("client")
        account = Store.read("account")
        history = Store.read("history").items || []
        access = ""; expires = 0; _cache = {}
        ready = true
    }
    function setClient(id, secret) { client = {id: id, secret: secret}; Store.write("client", client) }
    function forgetClient() { signOut(); client = {}; Store.write("client", {}) }

    // ---- Requests ----

    // callback(data, error): error is null or {reason, message}
    function http(method, url, headers, body, callback) {
        const x = new XMLHttpRequest()
        x.timeout = 20000
        let over = false
        const finish = (d, e) => { if (!over) { over = true; callback(d, e) } }
        x.ontimeout = () => finish(null, {reason: "offline", message: "YouTube did not answer."})
        x.onreadystatechange = () => {
            if (x.readyState !== XMLHttpRequest.DONE) return
            if (!x.status) return finish(null, {reason: "offline", message: "Check the TV's internet connection."})
            let data = {}
            try { data = JSON.parse(x.responseText || "{}") } catch (e) { }
            if (x.status < 300) return finish(data, null)
            const e = data.error || {}
            const reason = typeof e === "string" ? e : e.errors && e.errors[0] && e.errors[0].reason || String(x.status)
            finish(null, {status: x.status, reason: reason, message: explain(reason) || (typeof e === "object" && e.message || data.error_description || "YouTube answered with error " + x.status + ".").replace(/<[^>]*>/g, "")})
        }
        x.open(method, url)
        for (const h in headers) x.setRequestHeader(h, headers[h])
        x.send(body || undefined)
    }
    function explain(reason) {
        if (/quotaExceeded|dailyLimit|rateLimitExceeded/i.test(reason)) return "Today's limit for this app is used up. It starts again at midnight Pacific time."
        if (reason === "accessNotConfigured") return "The YouTube Data API is not turned on in your Google Cloud project."
        return ""
    }
    function form(o) { return Object.keys(o).map(k => k + "=" + encodeURIComponent(o[k])).join("&") }
    readonly property var formType: ({"Content-Type": "application/x-www-form-urlencoded"})

    function token(callback) {
        if (access && Date.now() < expires - 60000) return callback(null)
        if (!signedIn) return callback({reason: "signedOut", message: "Sign in first."})
        if (_waiting) { _waiting.push(callback); return }
        _waiting = [callback]
        http("POST", oauth + "/token", formType, form({client_id: client.id, client_secret: client.secret, refresh_token: account.refresh, grant_type: "refresh_token"}), (d, e) => {
            const all = _waiting
            _waiting = null
            if (d) _accept(d)
            else if (e.reason === "invalid_grant") { e.message = "Google ended this sign-in. Sign in again."; signOut() }
            all.forEach(f => f(e))
        })
    }
    function _accept(d) { access = d.access_token; expires = Date.now() + (d.expires_in || 3600) * 1000 }

    // `minutes`: an answer this old is good enough, which saves quota.
    function get(path, params, minutes, callback) {
        const url = api + "/" + path + "?" + form(params)
        const old = _cache[url]
        if (old && Date.now() - old.at < minutes * 60000) return callback(old.data, null)
        token(problem => {
            if (problem) return callback(null, problem)
            http("GET", url, {Authorization: "Bearer " + access}, "", (d, e) => {
                if (d) _cache[url] = {at: Date.now(), data: d}
                callback(d, e)
            })
        })
    }

    // ---- Sign-in with a code (OAuth for TVs) ----

    property var pending: null             // {code, url}
    property string signInProblem
    property var _poll: null
    property Timer poller: Timer { onTriggered: root._ask() }
    function startSignIn() {
        cancelSignIn()
        http("POST", oauth + "/device/code", formType, form({client_id: client.id, scope: "https://www.googleapis.com/auth/youtube.readonly"}), (d, e) => {
            if (e) {
                signInProblem = e.reason === "offline" ? e.message : "Google did not accept the API client (" + e.reason + "). It must be of the type “TVs and Limited Input devices”."
                return
            }
            _poll = {device: d.device_code, until: Date.now() + d.expires_in * 1000}
            pending = {code: d.user_code, url: d.verification_url || d.verification_uri}
            poller.interval = (d.interval || 5) * 1000
            poller.restart()
        })
    }
    function cancelSignIn() { poller.stop(); _poll = null; pending = null; signInProblem = "" }
    function _ask() {
        const p = _poll
        if (!p) return
        if (Date.now() > p.until) return startSignIn()
        http("POST", oauth + "/token", formType, form({client_id: client.id, client_secret: client.secret, device_code: p.device, grant_type: "urn:ietf:params:oauth:grant-type:device_code"}), (d, e) => {
            if (_poll !== p) return
            if (d) {
                _accept(d)
                _cache = {}
                cancelSignIn()
                account = {refresh: d.refresh_token, name: "", image: ""}
                Store.write("account", account)
                get("channels", {part: "snippet", mine: true}, 0, (c, e) => {
                    const me = c && c.items && c.items[0]
                    if (!me) return
                    account = Object.assign({}, account, {name: me.snippet.title, image: picture(me.snippet)})
                    Store.write("account", account)
                })
            } else if (e.reason === "access_denied") { cancelSignIn(); signInProblem = "The sign-in was refused on the other device." }
            else if (["authorization_pending", "slow_down", "offline"].includes(e.reason)) { if (e.reason === "slow_down") poller.interval += 5000; poller.restart() }
            else { cancelSignIn(); signInProblem = e.message }
        })
    }
    function signOut() {
        if (account.refresh) http("POST", oauth + "/revoke", formType, form({token: account.refresh}), () => {})
        account = {}; access = ""; _cache = {}
        Store.write("account", {})
    }

    // ---- From YouTube's answers to items ----

    function picture(s) { const t = s && s.thumbnails || {}; const p = t.medium || t.high || t.default; return p ? p.url : "" }
    function seconds(iso) {
        const m = /^P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$/.exec(iso || "")
        return m ? (m[1] || 0) * 86400 + (m[2] || 0) * 3600 + (m[3] || 0) * 60 + Number(m[4] || 0) : 0
    }
    // Search results arrive with HTML entities.
    function plain(s) { return (s || "").replace(/&#39;/g, "'").replace(/&quot;/g, "\"").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&") }
    function video(v) {
        const s = v.snippet, live = s.liveBroadcastContent
        return {id: v.id, kind: "video", title: s.title, channel: s.channelTitle, channelId: s.channelId, image: picture(s), published: s.publishedAt, seconds: seconds(v.contentDetails && v.contentDetails.duration),
                live: live === "live", upcoming: live === "upcoming", views: Number(v.statistics && v.statistics.viewCount) || 0, embeddable: !v.status || v.status.embeddable !== false}
    }
    // Lengths, view counts and live state come only from here; up to 50 videos cost one unit.
    function details(ids, callback) {
        if (!ids.length) return callback([], null)
        get("videos", {part: "snippet,contentDetails,statistics,status", id: ids.slice(0, 50).join(","), maxResults: 50}, 30, (d, e) => {
            if (e) return callback([], e)
            const found = {}
            for (const v of d.items || []) found[v.id] = video(v)
            callback(ids.map(i => found[i]).filter(v => v && !v.upcoming), null)
        })
    }
    function popular(callback) {
        get("videos", {part: "snippet,contentDetails,statistics,status", chart: "mostPopular", regionCode: region, maxResults: 30}, 60, (d, e) => callback(d ? d.items.map(video) : [], e))
    }
    function liked(callback) {
        get("videos", {part: "snippet,contentDetails,statistics,status", myRating: "like", maxResults: 30}, 5, (d, e) => callback(d ? d.items.map(video) : [], e))
    }
    function playlists(callback) {
        get("playlists", {part: "snippet,contentDetails", mine: true, maxResults: 50}, 10, (d, e) => callback(d ? d.items.map(p => ({id: p.id, kind: "playlist", title: p.snippet.title, count: p.contentDetails.itemCount, image: picture(p.snippet)})) : [], e))
    }
    // One page of a playlist: callback(items, error, token of the next page)
    function playlist(id, page, callback) {
        const q = {part: "contentDetails", playlistId: id, maxResults: 48}
        if (page) q.pageToken = page
        get("playlistItems", q, 10, (d, e) => { if (e) callback([], e); else details(d.items.map(i => i.contentDetails.videoId), (v, e) => callback(v, e, d.nextPageToken || "")) })
    }
    function uploads(channelId) { return "UU" + channelId.slice(2) }
    function subscriptions(callback) {
        const all = []
        const more = page => {
            const q = {part: "snippet", mine: true, maxResults: 50, order: "relevance"}
            if (page) q.pageToken = page
            get("subscriptions", q, 30, (d, e) => {
                if (e) return callback(all, e)
                for (const s of d.items) all.push({id: s.snippet.resourceId.channelId, kind: "channel", title: s.snippet.title, image: picture(s.snippet)})
                if (d.nextPageToken && all.length < 200) more(d.nextPageToken); else callback(all, null)
            })
        }
        more("")
    }
    // The newest videos of the channels YouTube ranks first. One unit for each channel, so not all of them.
    function newest(callback) {
        subscriptions((channels, e) => {
            if (e && !channels.length) return callback([], e)
            const some = channels.slice(0, 40), found = []
            let left = some.length
            if (!left) return callback([], null)
            for (const c of some) get("playlistItems", {part: "contentDetails", playlistId: uploads(c.id), maxResults: 5}, 15, (d, e) => {
                if (d) for (const i of d.items) found.push({id: i.contentDetails.videoId, at: i.contentDetails.videoPublishedAt || ""})
                if (--left) return
                found.sort((a, b) => a.at < b.at ? 1 : a.at > b.at ? -1 : 0)
                // A minute or less is a Short, made for phones.
                details(found.slice(0, 50).map(f => f.id), (v, e) => callback(v.filter(x => x.live || x.seconds > 60), e))
            })
        })
    }
    // Costs one of the day's 100 searches.
    function search(text, callback) {
        get("search", {part: "snippet", q: text, type: "video,channel", maxResults: 40, regionCode: region, safeSearch: "moderate"}, 120, (d, e) => {
            if (e) return callback([], [], e)
            const channels = [], ids = []
            for (const r of d.items) {
                if (r.id.channelId) channels.push({id: r.id.channelId, kind: "channel", title: plain(r.snippet.title), image: picture(r.snippet)})
                else if (r.id.videoId) ids.push(r.id.videoId)
            }
            details(ids, (v, e) => callback(v, channels, e))
        })
    }

    // ---- Watched on this TV ----

    readonly property var unfinished: history.filter(h => h.position > 20 && h.duration && h.position < h.duration * 0.95)
    function watched(id) { return history.find(h => h.id === id) || null }
    function progress(item) { const h = watched(item.id); return h && h.duration ? (h.ended ? 1 : h.position / h.duration) : 0 }
    function remember(item, position, duration, ended) {
        if (!item) return
        history = [Object.assign({}, item, {position: position, duration: duration, ended: ended, at: Math.floor(Date.now() / 1000)})].concat(history.filter(h => h.id !== item.id)).slice(0, 100)
        saving.start()
    }
    function forget(id) { history = history.filter(h => h.id !== id); saving.start() }
    function clearHistory() { history = []; saving.start() }
    property Timer saving: Timer { interval: 2000; onTriggered: root.saveNow() }
    function saveNow() { saving.stop(); if (ready) Store.write("history", history.length ? {items: history} : {}) }

    // ---- Words ----

    function count(n) { return n >= 1e9 ? (n / 1e9).toFixed(1) + "B" : n >= 1e6 ? (n / 1e6).toFixed(n >= 1e7 ? 0 : 1) + "M" : n >= 1e3 ? Math.round(n / 1e3) + "K" : String(n) }
    function ago(date) {
        const s = (Date.now() - new Date(date).getTime()) / 1000
        for (const [n, unit] of [[31536000, "year"], [2592000, "month"], [604800, "week"], [86400, "day"], [3600, "hour"], [60, "minute"]])
            if (s >= n) { const k = Math.floor(s / n); return k + " " + unit + (k === 1 ? "" : "s") + " ago" }
        return "just now"
    }
    function clock(s) {
        const two = n => String(n).padStart(2, "0"), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60
        return (h ? h + ":" + two(m) : m) + ":" + two(Math.floor(s) % 60)
    }
    function caption(i) {
        if (i.kind === "playlist") return i.count + (i.count === 1 ? " video" : " videos")
        if (i.kind !== "video") return ""
        return [i.channel, i.live ? "" : i.published ? ago(i.published) : ""].filter(Boolean).join(" · ")
    }
}
