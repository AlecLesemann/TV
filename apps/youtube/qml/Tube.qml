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
    property var client: ({})              // {id, secret, key}, from Google Cloud; the API key is optional
    property var account: ({})             // {refresh, name, image, likes: may this sign-in like videos}
    property var history: []               // newest first, with position and duration in seconds
    property string access
    property real expires: 0
    property bool ready: false
    readonly property bool hasClient: !!client.id
    readonly property bool signedIn: !!account.refresh
    readonly property string region: (Qt.locale().name.split("_")[1] || "US").slice(0, 2)
    property var _cache: ({})
    property var _waiting: null            // requests that wait for a new access token
    property var _flying: ({})             // url -> callbacks of the request that is on its way
    property int _era: 0                   // goes up when the account or profile changes: older answers don't count
    readonly property var changed: ({reason: "changed", message: "The account on this TV was changed."})

    property DBusService apps: DBusService { service: "Apps1" }
    property DBusService profiles: DBusService {
        service: "Profiles1"
        onPropsChanged: if (props.Active) root.load(props.Active)
    }
    // Without the profile service, the default profile.
    property Timer fallback: Timer { interval: 1500; running: !root.ready; onTriggered: root.load("default") }

    function load(profile) {
        if (ready && Store.profile === profile) return
        if (saving.running) saveNow()       // into the profile that watched it
        cancelSignIn()
        Store.profile = profile
        const c = clientOf(Store.read("client"))
        client = c.id ? c : {}
        account = Store.read("account")
        history = Store.read("history").items || []
        _reset()
        ready = true
    }
    function _reset() { _era++; access = ""; expires = 0; _cache = {}; _waiting = null; _flying = {} }
    // From our own {id, secret}, or the file as Google Cloud gives it. Returns {} for anything that can't be a client.
    function clientOf(o) {
        const c = o.installed || o.web || o, id = String(c.id || c.client_id || "").trim(), secret = String(c.secret || c.client_secret || "").trim()
        if (!Store.goodClient(id, secret)) return {}
        return Store.goodKey(o.key || "") ? {id: id, secret: secret, key: o.key.trim()} : {id: id, secret: secret}
    }
    function setClient(id, secret, key) {
        const c = clientOf({id: id, secret: secret, key: key})
        if (!c.id) return false
        client = c
        return Store.write("client", c)
    }
    function setKey(key) {
        if (!Store.goodKey(key)) return false
        client = Object.assign({}, client, {key: key.trim()})
        return Store.write("client", client)
    }
    function forgetClient() { signOut(); client = {}; Store.write("client", {}) }

    // ---- Requests ----

    // callback(data, error): error is null or {reason, message}
    function http(method, url, headers, body, callback) {
        const x = new XMLHttpRequest()
        let over = false
        const finish = (d, e) => { if (!over) { over = true; patience.destroy(); _tell(callback, d, e) } }
        // XMLHttpRequest in QML has no time limit of its own.
        const patience = _timer.createObject(root)
        patience.triggered.connect(() => { finish(null, {reason: "offline", message: "YouTube did not answer."}); x.abort() })
        x.onreadystatechange = () => {
            if (x.readyState !== XMLHttpRequest.DONE) return
            if (!x.status) return finish(null, {reason: "offline", message: "Check the TV's internet connection."})
            let data = null
            try { data = JSON.parse(x.responseText || "{}") } catch (e) { }
            // Such as the sign-in page of a hotel network.
            if (x.status < 300) return data ? finish(data, null) : finish(null, {reason: "offline", message: "This network did not let the TV reach YouTube."})
            data = data || {}
            const e = data.error || {}
            const reason = typeof e === "string" ? e : e.errors && e.errors[0] && e.errors[0].reason || String(x.status)
            finish(null, {status: x.status, reason: reason, message: explain(reason) || (typeof e === "object" && e.message || data.error_description || "YouTube answered with error " + x.status + ".").replace(/<[^>]*>/g, "")})
        }
        x.open(method, url)
        for (const h in headers) x.setRequestHeader(h, headers[h])
        x.send(body || undefined)
    }
    property int patience: 20000           // milliseconds
    property Component _timer: Component { Timer { interval: root.patience; running: true } }
    // A page may be gone when its answer comes. That must not stop the others that wait for the same answer.
    function _tell(callback, ...answer) { try { callback(...answer) } catch (e) { console.warn("youtube: " + e) } }
    function explain(reason) {
        if (/^(userR|r)ateLimitExceeded$|^rate_limit_exceeded$/.test(reason)) return "YouTube is getting too many requests from this TV. Try again in a few minutes."
        if (/^(invalid|unauthorized|deleted|disabled)_client$/.test(reason)) return "Google does not accept this TV's API client. It must still exist in Google Cloud, be of the type “TVs and Limited Input devices”, and have the right secret."
        if (reason === "access_denied" || reason === "org_internal") return "Google did not allow this sign-in. If your Google Cloud project is for personal use, only the Google account that made the project can sign in here."
        if (reason === "insufficientPermissions") return "This sign-in does not include YouTube. Sign out, then sign in again and allow everything Google asks."
        if (/quotaExceeded|dailyLimit/i.test(reason)) return "Today's limit for this app is used up. It starts again at midnight Pacific time."
        if (reason === "commentsDisabled") return "Comments are turned off for this video."
        if (reason === "videoRatingDisabled") return "This video can't be liked."
        if (reason === "accessNotConfigured") return "The YouTube Data API is not turned on in your Google Cloud project."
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
        http("POST", oauth + "/token", formType, form({client_id: client.id, client_secret: client.secret, refresh_token: account.refresh, grant_type: "refresh_token"}), (d, e) => {
            if (era !== _era) return all.forEach(f => _tell(f, changed))
            _waiting = null
            if (d && !d.access_token) e = {reason: "offline", message: "Google's answer could not be read."}
            if (!e) _accept(d)
            else if (e.reason === "invalid_grant") { e.message = "Google ended this sign-in. Sign in again."; _drop() }
            all.forEach(f => _tell(f, e))
        })
    }
    function _accept(d) { access = d.access_token; expires = Date.now() + (d.expires_in || 3600) * 1000 }

    // With the sign-in. A token that ended early is replaced once.
    function _signed(method, url, done, body) {
        const era = _era
        const ask = again => token(problem => {
            if (problem) return done(null, problem)
            const used = access
            http(method, url, Object.assign({Authorization: "Bearer " + used}, body ? {"Content-Type": "application/json"} : {}), body || "", (d, e) => {
                if (!e || e.status !== 401 || again || era !== _era) return done(d, e)
                if (access === used) access = ""
                ask(true)
            })
        })
        ask(false)
    }
    // `minutes`: an answer this old is good enough, which saves quota.
    function get(path, params, minutes, callback, withKey) {
        const url = api + "/" + path + "?" + form(params)
        const old = _cache[url]
        if (old && Date.now() - old.at < minutes * 60000) return callback(old.data, null)
        if (_flying[url]) { _flying[url].push(callback); return }
        const all = [callback], era = _era
        _flying[url] = all
        const done = (d, e) => {
            if (era !== _era) { d = null; if (!e || e.reason !== "invalid_grant") e = changed }
            else {
                delete _flying[url]
                if (d) _keep(url, d)
                else if (old && (e.reason === "offline" || e.status >= 500 || /quota|limit/i.test(e.reason))) { d = old.data; e = null } // an old answer beats none
            }
            all.forEach(f => _tell(f, d, e))
        }
        if (withKey && client.key) http("GET", url + "&key=" + encodeURIComponent(client.key), {}, "", done)
        else _signed("GET", url, done)
    }
    function _keep(url, data) {
        _cache[url] = {at: Date.now(), data: data}
        const all = Object.keys(_cache)
        if (all.length > 300) all.sort((a, b) => _cache[a].at - _cache[b].at).slice(0, 100).forEach(k => delete _cache[k])
    }

    // ---- Sign-in with a code (OAuth for TVs) ----

    property var pending: null             // {code, url}
    property string signInProblem
    property var _poll: null
    property Timer poller: Timer { onTriggered: root._ask() }
    property int _try: 0
    // To look and to like. Google offers TVs only this and "youtube.readonly"; writing comments needs a third one.
    readonly property string scope: "https://www.googleapis.com/auth/youtube"
    function startSignIn() {
        cancelSignIn()
        const mine = _try
        http("POST", oauth + "/device/code", formType, form({client_id: client.id, scope: scope}), (d, e) => {
            if (mine !== _try) return
            if (d && !(d.device_code && d.user_code)) e = {reason: "offline", message: "Google's answer could not be read."}
            if (e) { signInProblem = e.message; return }
            _poll = {device: d.device_code, until: Date.now() + (d.expires_in || 1800) * 1000}
            pending = {code: d.user_code, url: d.verification_url || d.verification_uri || "https://www.google.com/device"}
            poller.interval = (d.interval || 5) * 1000
            poller.restart()
        })
    }
    function cancelSignIn() { _try++; poller.stop(); _poll = null; pending = null; signInProblem = "" }
    function _ask() {
        const p = _poll
        if (!p) return
        if (Date.now() > p.until) return startSignIn()
        http("POST", oauth + "/token", formType, form({client_id: client.id, client_secret: client.secret, device_code: p.device, grant_type: "urn:ietf:params:oauth:grant-type:device_code"}), (d, e) => {
            if (_poll !== p) return
            if (d && !(d.access_token && d.refresh_token)) { d = null; e = {reason: "unreadable", message: "Google's answer could not be read."} }
            // People can untick it on Google's page.
            if (d && d.scope && !d.scope.split(" ").some(x => x === scope || x === scope + ".readonly")) { d = null; e = {reason: "insufficientPermissions", message: explain("insufficientPermissions")} }
            if (d) {
                cancelSignIn()
                _reset()
                _accept(d)
                account = {refresh: d.refresh_token, name: "", image: "", likes: !d.scope || d.scope.split(" ").includes(scope)}
                Store.write("account", account)
                get("channels", {part: "snippet", mine: true}, 0, (c, e) => {
                    const me = c && c.items && c.items[0]
                    if (!me) return
                    account = Object.assign({}, account, {name: me.snippet.title, image: picture(me.snippet)})
                    Store.write("account", account)
                })
            } else if (e.reason === "expired_token") startSignIn()
            else if (["authorization_pending", "slow_down", "offline"].includes(e.reason) || e.status >= 500) { if (e.reason === "slow_down") poller.interval += 5000; poller.restart() }
            else { cancelSignIn(); signInProblem = e.message }
        })
    }
    function signOut() {
        if (account.refresh) http("POST", oauth + "/revoke", formType, form({token: account.refresh}), () => {})
        _drop()
    }
    function _drop() {
        _reset()
        account = {}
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
        return {id: v.id, kind: "video", title: s.title, channel: s.channelTitle, channelId: s.channelId, image: picture(s), published: s.publishedAt, comments: Number(v.statistics && v.statistics.commentCount) || 0, seconds: seconds(v.contentDetails && v.contentDetails.duration),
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
    function description(id, callback) {
        get("videos", {part: "snippet", id: id}, 60, (d, e) => callback(d && d.items && d.items.length ? d.items[0].snippet.description || "" : "", e))
    }
    // ---- Likes and comments ----

    function rating(id, callback) {
        get("videos/getRating", {id: id}, 0, (d, e) => callback(!!(d && d.items && d.items[0] && d.items[0].rating === "like"), e))
    }
    function rate(id, like, callback) {
        const era = _era
        const url = api + "/videos/rate?" + form({id: id, rating: like ? "like" : "none"})
        const done = (d, e) => {
            if (era !== _era) return
            if (e && e.reason === "insufficientPermissions") { account = Object.assign({}, account, {likes: false}); Store.write("account", account) }
            if (!e) for (const k of Object.keys(_cache)) if (k.includes("myRating=")) delete _cache[k]
            callback(e)
        }
        // YouTube wants no body. But Qt then sends no length either, which HTTP/1.1 servers may refuse with 411.
        _signed("POST", url, (d, e) => e && e.status === 411 ? _signed("POST", url, done, "{}") : done(d, e))
    }
    // Google's documents promise comments to an API key, or to a permission that TVs can't get. callback(comments, error, next page)
    function _comments(path, params, page, callback) {
        const q = Object.assign({part: "snippet", maxResults: 30, textFormat: "plainText"}, params)
        if (page) q.pageToken = page
        get(path, q, 10, (d, e) => {
            if (e && client.key && /api.?key|^key|^ipRefererBlocked$/i.test(e.reason + " " + e.message)) e = {reason: "key", message: "Google does not accept this TV's API key. Change it on your account page in this app."}
            else if (e && !client.key && e.reason === "insufficientPermissions") e = {reason: "noKey", message: "YouTube shows comments only to apps with an API key. It is free: add one on your account page in this app, under “Comments”."}
            if (e) return callback([], e, "")
            callback((d.items || []).map(t => {
                const c = t.snippet.topLevelComment || t, s = c.snippet
                return {id: c.id, author: s.authorDisplayName || "", image: s.authorProfileImageUrl || "", text: s.textDisplay || "", likes: s.likeCount ? count(s.likeCount) : "", ago: ago(s.publishedAt), replies: t.snippet.totalReplyCount || 0}
            }), null, d.nextPageToken || "")
        }, true)
    }
    function comments(video, page, callback) { _comments("commentThreads", {videoId: video, order: "relevance"}, page, callback) }
    function replies(comment, page, callback) { _comments("comments", {parentId: comment}, page, callback) }

    function popular(callback) {
        get("videos", {part: "snippet,contentDetails,statistics,status", chart: "mostPopular", regionCode: region, maxResults: 30}, 60, (d, e) => callback(d ? (d.items || []).map(video) : [], e))
    }
    function liked(callback) {
        get("videos", {part: "snippet,contentDetails,statistics,status", myRating: "like", maxResults: 30}, 5, (d, e) => callback(d ? (d.items || []).map(video) : [], e))
    }
    function playlists(callback) {
        get("playlists", {part: "snippet,contentDetails", mine: true, maxResults: 50}, 10, (d, e) => callback(d ? (d.items || []).map(p => ({id: p.id, kind: "playlist", title: p.snippet.title, count: p.contentDetails.itemCount, image: picture(p.snippet)})) : [], e))
    }
    // One page of a playlist: callback(items, error, token of the next page)
    function playlist(id, page, callback) {
        const q = {part: "contentDetails", playlistId: id, maxResults: 48}
        if (page) q.pageToken = page
        get("playlistItems", q, 10, (d, e) => { if (e) callback([], e); else details((d.items || []).map(i => i.contentDetails.videoId), (v, e) => callback(v, e, d.nextPageToken || "")) })
    }
    function uploads(channelId) { return "UU" + channelId.slice(2) }
    function subscriptions(callback) {
        const all = []
        const more = page => {
            const q = {part: "snippet", mine: true, maxResults: 50, order: "relevance"}
            if (page) q.pageToken = page
            get("subscriptions", q, 30, (d, e) => {
                if (e) return callback(all, e)
                for (const s of d.items || []) all.push({id: s.snippet.resourceId.channelId, kind: "channel", title: s.snippet.title, image: picture(s.snippet)})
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
            let left = some.length, trouble = null
            if (!left) return callback([], null)
            for (const c of some) get("playlistItems", {part: "contentDetails", playlistId: uploads(c.id), maxResults: 5}, 15, (d, e) => {
                if (d) for (const i of d.items || []) found.push({id: i.contentDetails.videoId, at: i.contentDetails.videoPublishedAt || ""})
                else if (e.status !== 404) trouble = e           // 404: a channel without videos
                if (--left) return
                if (!found.length) return callback([], trouble)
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
            for (const r of d.items || []) {
                if (r.id.channelId) channels.push({id: r.id.channelId, kind: "channel", title: plain(r.snippet.title), image: picture(r.snippet)})
                else if (r.id.videoId) ids.push(r.id.videoId)
            }
            details(ids, (v, e) => callback(v, channels, e))
        })
    }

    // ---- Watched on this TV ----

    readonly property var unfinished: history.filter(h => !h.ended && h.position > 20 && h.duration && h.position < h.duration * 0.95)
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
