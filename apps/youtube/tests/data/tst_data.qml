import QtQuick
import QtTest
import TV.YouTube

TestCase {
    id: test
    name: "YouTubeData"
    readonly property string goodId: "123-abc.apps.googleusercontent.com"
    readonly property string goodSecret: "TEST-abcdefghijkl"
    property var calls: []                  // {path, query, body}
    property var oauth: ({})                // path -> function(body), replaces the usual answer
    property var api: ({})                  // path -> function(query)
    property int tokens: 0

    FakeServer {
        id: google
        answer: (method, path, query, body) => {
            test.calls.push({path: path, query: query, body: body})
            const part = path.slice(path.lastIndexOf("/") + 1), own = path.startsWith("/oauth") ? test.oauth : test.api
            if (own[part]) return own[part](path.startsWith("/oauth") ? body : query)
            if (path.startsWith("/oauth")) return test.usualOauth(part, body)
            return test.usualApi(part, query)
        }
    }
    SetupLink { id: link }
    SignalSpy { id: received; target: link; signalName: "received" }

    function ok(o, delay) { return {status: 200, body: JSON.stringify(o), delay: delay || 0} }
    function oauthError(status, reason) { return {status: status, body: JSON.stringify({error: reason, error_description: reason})} }
    function apiError(status, reason) { return {status: status, body: JSON.stringify({error: {code: status, message: "raw", errors: [{reason: reason}]}})} }
    function usualOauth(part, body) {
        if (part === "code") return ok({device_code: "dev", user_code: "ABCD-EFGH", verification_url: "https://www.google.com/device", expires_in: 1800, interval: 0.05})
        if (part === "token") return ok(Object.assign({access_token: "access" + (++tokens), expires_in: 3600, scope: Tube.scope}, body.device_code ? {refresh_token: "refresh1"} : {}))
        return ok({})
    }
    function vid(id, more) {
        return Object.assign({id: id, snippet: {title: "Title " + id, channelTitle: "Chan", channelId: "UCx", publishedAt: "2026-01-01T00:00:00Z", liveBroadcastContent: "none", thumbnails: {medium: {url: "pic"}}},
            contentDetails: {duration: "PT10M5S"}, statistics: {viewCount: "1500"}, status: {embeddable: true}}, more || {})
    }
    function usualApi(part, q) {
        if (part === "channels") return ok({items: [{snippet: {title: "Me", thumbnails: {default: {url: "me.jpg"}}}}]})
        if (part === "videos") return ok({items: q.id ? q.id.split(",").map(i => vid(i)) : [vid("p1"), vid("p2")]})
        if (part === "subscriptions") { const n = Number(q.pageToken || 0); return ok({nextPageToken: n < 50 ? "50" : undefined, items: Array.from({length: n ? 10 : 50}, (_, i) => ({snippet: {title: "C" + (n + i), resourceId: {channelId: "UC" + (n + i)}}}))}) }
        if (part === "playlistItems") return ok({nextPageToken: "next", items: [{contentDetails: {videoId: "v" + q.playlistId, videoPublishedAt: "2026-01-" + String(10 + Number(q.playlistId.slice(2)) % 20) + "T00:00:00Z"}}]})
        if (part === "search") return ok({items: [{id: {channelId: "UC1"}, snippet: {title: "A &amp; B&#39;s"}}, {id: {videoId: "s1"}, snippet: {title: "x"}}]})
        return ok({items: []})
    }
    function count(part) { return calls.filter(c => c.path.endsWith("/" + part)).length }
    function box() { const b = {n: 0}; b.take = (...a) => { b.n++; b.a = a }; return b }
    function got(b) { tryVerify(() => b.n > 0, 5000); compare(b.n, 1); return b.a }
    function signIn() { Tube.startSignIn(); tryVerify(() => Tube.signedIn && Tube.account.name === "Me", 5000); calls = [] }

    function init() {
        google.setOnline(true)
        oauth = {}; api = {}
        Tube.patience = 20000
        Tube.load(Store.profile === "a" ? "b" : "a")
        Tube.cancelSignIn()
        Tube._drop(); Tube.clearHistory(); Tube.saveNow()
        Tube.setClient(goodId, goodSecret)
        calls = []
    }

    // ---- Likes and comments ----

    function comment(id, more) { return {id: id, snippet: Object.assign({authorDisplayName: "@a", textDisplay: "<b>hi</b> & bye", likeCount: 1500, publishedAt: "2026-01-01T00:00:00Z"}, more || {})} }
    function test_comments() {
        signIn()
        api = {commentThreads: q => q.key ? ok({nextPageToken: "n", items: [{snippet: {topLevelComment: comment("c1"), totalReplyCount: 2}}]}) : apiError(403, "insufficientPermissions"), comments: q => ok({items: [comment("r1", {likeCount: 0})]})}
        let b = box(); Tube.comments("v", "", b.take); compare(got(b)[1].reason, "noKey")
        verify(!Tube.setKey("short")); verify(!Tube.setKey(goodId)); verify(Tube.setKey(" AIza" + "k".repeat(35) + " ")); compare(Tube.client.id, goodId)
        b = box(); Tube.comments("v", "", b.take); let a = got(b); compare(a[1], null); compare(a[2], "n")
        compare(a[0][0].text, "<b>hi</b> & bye"); compare(a[0][0].replies, 2); compare(a[0][0].likes, "2K")
        b = box(); Tube.replies("c1", "", b.take); a = got(b); compare(a[0][0].id, "r1"); compare(a[0][0].likes, ""); compare(calls[calls.length - 1].query.parentId, "c1")
        api = {commentThreads: q => apiError(403, "commentsDisabled")}
        b = box(); Tube.comments("w", "", b.take); verify(/turned off/.test(got(b)[1].message))
        api = {commentThreads: q => ({status: 400, body: JSON.stringify({error: {message: "API key not valid. Please pass a valid API key.", errors: [{reason: "badRequest"}]}})})}
        b = box(); Tube.comments("x", "", b.take); compare(got(b)[1].reason, "key")
    }
    function test_like() {
        signIn(); verify(Tube.account.likes)
        api = {getRating: q => ok({items: [{rating: "like"}]}), rate: q => ({status: 204, body: ""})}
        let b = box(); Tube.rating("v", b.take); compare(got(b)[0], true)
        b = box(); Tube.liked(b.take); got(b); b = box(); Tube.rate("v", false, b.take); compare(got(b)[0], null); compare(calls[calls.length - 1].query.rating, "none")
        const n = count("videos"); b = box(); Tube.liked(b.take); got(b); compare(count("videos"), n + 1)
        api = {rate: q => apiError(403, "insufficientPermissions")}
        b = box(); Tube.rate("v", true, b.take); compare(got(b)[0].reason, "insufficientPermissions"); verify(!Tube.account.likes); verify(Tube.signedIn)
    }
    function test_sign_in_that_only_looks() {
        oauth = {token: b => ok({access_token: "a", refresh_token: "r", scope: Tube.scope + ".readonly"})}
        signIn(); verify(!Tube.account.likes)
    }

    // ---- Client file ----

    function test_client_files() {
        const own = "youtube-client.json"
        verify(google.isPrivate(own))
        google.put(own, ""); google.put("given.json", JSON.stringify({installed: {client_id: goodId, client_secret: goodSecret}}))
        Tube.load("c1"); verify(Tube.hasClient); compare(Tube.client.secret, goodSecret)
        google.put("given.json", "{broken"); Tube.load("c2"); verify(!Tube.hasClient)
        google.put("given.json", JSON.stringify({client_id: goodId, client_secret: "PASTE-THE-CLIENT-SECRET-HERE"})); Tube.load("c3"); verify(!Tube.hasClient)
        google.put("given.json", ""); Tube.load("c4"); verify(!Tube.hasClient)
        verify(!Tube.setClient(goodId, "PASTE-THE-CLIENT-SECRET-HERE")); verify(!Tube.setClient("nonsense", goodSecret)); verify(!Tube.setClient(goodId, ""))
        verify(!Tube.hasClient); compare(google.text(own), "")
        verify(Tube.setClient(" " + goodId + "\n", goodSecret)); compare(Tube.client.id, goodId)
    }
    function post(url, body) {
        const b = box(), x = new XMLHttpRequest()
        x.onreadystatechange = () => { if (x.readyState === XMLHttpRequest.DONE) b.take(x.status) }
        x.open(body === undefined ? "GET" : "POST", url); x.send(body)
        return got(b)[0]
    }
    function test_setup_form() {
        link.active = true
        if (!link.address) skip("no network here")
        const at = link.address.replace(/\/\/[^:]+/, "//127.0.0.1")
        received.clear()
        compare(post(at), 200)
        compare(post(at + "x", "{}"), 404)
        compare(post(at, "nonsense"), 400)
        compare(post(at, JSON.stringify({id: goodId, secret: "PASTE-THE-CLIENT-SECRET-HERE"})), 400)
        compare(received.count, 0)
        compare(post(at, JSON.stringify({id: goodId, secret: goodSecret})), 200)
        compare(received.count, 1)
        link.active = false
    }

    // ---- Sign-in ----

    function test_sign_in() {
        let left = 2
        oauth = {token: b => b.device_code && left-- > 0 ? oauthError(428, "authorization_pending") : usualOauth("token", b)}
        Tube.startSignIn()
        tryVerify(() => Tube.pending); compare(Tube.pending.code, "ABCD-EFGH")
        tryVerify(() => Tube.account.name === "Me")
        compare(Tube.pending, null)
        verify(google.isPrivate("profiles/" + Store.profile + "/apps/youtube/account.json"))
        const p = Store.profile
        Tube.load("other"); verify(!Tube.signedIn)
        Tube.load(p); verify(Tube.signedIn); compare(Tube.access, "")
    }
    function test_slow_down_and_server_trouble() {
        let n = 0
        oauth = {token: b => ++n === 1 ? {status: 503, body: "<html>"} : n === 2 ? oauthError(403, "slow_down") : usualOauth("token", b)}
        Tube.startSignIn()
        tryVerify(() => n === 2); tryVerify(() => Tube.poller.interval >= 5000)
        verify(Tube.pending); verify(Tube.poller.running)
    }
    function test_refused_data() { return [
        {tag: "denied", status: 403, reason: "access_denied", says: /only the Google account that made/},
        {tag: "secret", status: 401, reason: "invalid_client", says: /API client/},
        {tag: "scope", scope: "email", says: /allow everything/}] }
    function test_refused(row) {
        oauth = {token: b => row.scope ? ok({access_token: "a", refresh_token: "r", scope: row.scope}) : oauthError(row.status, row.reason)}
        Tube.startSignIn()
        tryVerify(() => Tube.signInProblem !== "")
        verify(row.says.test(Tube.signInProblem), Tube.signInProblem)
        verify(!Tube.signedIn); compare(Tube.pending, null); verify(!Tube.poller.running)
    }
    function test_wrong_client_type() {
        oauth = {code: () => oauthError(401, "invalid_client")}
        Tube.startSignIn(); tryVerify(() => Tube.signInProblem !== ""); verify(/TVs and Limited/.test(Tube.signInProblem))
    }
    function test_expired_code_gives_new_one() {
        let n = 0
        oauth = {token: b => ++n === 1 ? oauthError(400, "expired_token") : usualOauth("token", b)}
        Tube.startSignIn(); tryVerify(() => Tube.signedIn); compare(count("code"), 2)
    }
    function test_leaving_the_page() {
        oauth = {code: b => Object.assign(usualOauth("code", b), {delay: 100})}
        Tube.startSignIn(); Tube.cancelSignIn(); wait(300)
        compare(Tube.pending, null); compare(count("token"), 0)
    }
    function test_profile_switch_during_sign_in() {
        oauth = {token: b => Object.assign(usualOauth("token", b), {delay: 150})}
        Tube.startSignIn(); tryVerify(() => count("token") === 1)
        Tube.load("bystander"); wait(300)
        verify(!Tube.signedIn); compare(google.text("profiles/bystander/apps/youtube/account.json"), "")
    }

    // ---- Tokens ----

    function test_one_refresh_for_many() {
        signIn(); Tube.access = ""
        const a = box(), b = box(), c = box()
        Tube.popular(a.take); Tube.liked(() => { throw new Error("page is gone") }); Tube.playlists(c.take); Tube.search("x", b.take)
        got(a); got(b); got(c)
        compare(count("token"), 1)
    }
    function test_token_ended_early() {
        signIn()
        let n = 0
        api = {videos: q => ++n === 1 ? apiError(401, "authError") : usualApi("videos", q)}
        const b = box(); Tube.popular(b.take); compare(got(b)[0].length, 2); compare(count("token"), 1)
        api = {videos: () => apiError(401, "authError")}; n = 0; calls = []
        const c = box(); Tube.liked(c.take); verify(got(c)[1]); compare(count("videos"), 2)
    }
    function test_revoked() {
        signIn(); Tube.access = ""
        oauth = {token: () => oauthError(400, "invalid_grant")}
        const b = box(), c = box(); Tube.popular(b.take); Tube.liked(c.take)
        compare(got(b)[1].reason, "invalid_grant"); compare(got(c)[1].reason, "invalid_grant")
        verify(!Tube.signedIn); compare(google.text("profiles/" + Store.profile + "/apps/youtube/account.json"), "")
    }
    function test_offline_keeps_the_sign_in() {
        signIn(); Tube.access = ""; google.setOnline(false)
        const b = box(); Tube.popular(b.take); compare(got(b)[1].reason, "offline"); verify(Tube.signedIn)
    }
    function test_sign_out() {
        signIn(); Tube.signOut(); verify(!Tube.signedIn); tryVerify(() => count("revoke") === 1)
        compare(calls.find(c => c.path.endsWith("revoke")).body.token, "refresh1")
    }
    function test_profile_switch_during_request() {
        signIn()
        api = {videos: q => Object.assign(usualApi("videos", q), {delay: 150})}
        const b = box(); Tube.popular(b.take); tryVerify(() => count("videos") === 1)
        Tube.load("bystander"); compare(got(b)[1].reason, "changed"); compare(Object.keys(Tube._cache).length, 0)
        Tube.load("a")
    }

    // ---- Data ----

    function test_cache_and_sharing() {
        signIn()
        const a = box(), b = box(), c = box()
        Tube.popular(a.take); Tube.popular(b.take); got(a); got(b)
        Tube.popular(c.take); compare(got(c)[0].length, 2)
        compare(count("videos"), 1)
    }
    function test_quota() {
        signIn()
        const a = box(); Tube.popular(a.take); got(a)
        for (const k in Tube._cache) Tube._cache[k].at = 0
        api = {videos: () => apiError(403, "quotaExceeded"), search: () => apiError(429, "rateLimitExceeded")}
        const b = box(); Tube.popular(b.take); compare(got(b)[0].length, 2, "the old answer")
        const c = box(); Tube.liked(c.take); verify(/midnight Pacific/.test(got(c)[1].message))
        const d = box(); Tube.search("x", d.take); verify(/few minutes/.test(got(d)[2].message))
    }
    function test_silence_and_hotel_network() {
        signIn(); Tube.patience = 200
        api = {videos: () => null}
        const a = box(); Tube.popular(a.take); compare(got(a)[1].reason, "offline")
        api = {videos: () => ({status: 200, body: "<html>Welcome to the hotel</html>"})}
        const b = box(); Tube.popular(b.take); compare(got(b)[1].reason, "offline")
    }
    function test_newest() {
        signIn()
        api = {videos: q => ok({items: q.id.split(",").map((i, n) => vid(i, n === 0 ? {contentDetails: {duration: "PT45S"}} : {}))}),
               playlistItems: q => q.playlistId === "UU3" ? apiError(404, "playlistNotFound") : usualApi("playlistItems", q)}
        const a = box(), b = box(); Tube.newest(a.take); Tube.newest(b.take)
        const v = got(a)[0]; got(b)
        compare(v.length, 38)               // 40 channels, one without videos, one Short
        compare(a.a[1], null)
        compare(count("playlistItems"), 40); compare(count("videos"), 1)
        const order = calls.find(c => c.path.endsWith("videos")).query.id.split(",").map(i => Number(i.slice(3)) % 20)
        compare(order, order.slice().sort((x, y) => y - x))
    }
    function test_newest_says_what_is_wrong() {
        signIn(); api = {playlistItems: () => apiError(403, "quotaExceeded")}
        const a = box(); Tube.newest(a.take); compare(got(a)[1].reason, "quotaExceeded")
    }
    function test_search_and_lists() {
        signIn()
        const a = box(); Tube.search("x", a.take); got(a)
        compare(a.a[1][0].title, "A & B's"); compare(a.a[0][0].seconds, 605); compare(a.a[0][0].views, 1500)
        const b = box(); Tube.subscriptions(b.take); compare(got(b)[0].length, 60)
        const c = box(); Tube.playlist("PL1", "", c.take); got(c); compare(c.a[2], "next"); compare(c.a[0].length, 1)
        const d = box(); Tube.playlists(d.take); compare(got(d)[0], [])
        api = {videos: () => ok({})}; const e = box(); Tube.liked(e.take); compare(got(e)[0], [])
    }

    // ---- History ----

    function test_history() {
        const a = {id: "h1", kind: "video", title: "One"}, b = {id: "h2", kind: "video", title: "Two"}
        Tube.remember(a, 100, 600, false); Tube.remember(b, 50, 600, false); Tube.remember(a, 300, 600, false)
        compare(Tube.history.map(h => h.id), ["h1", "h2"]); compare(Tube.progress(a), 0.5); compare(Tube.unfinished.length, 2)
        Tube.remember(b, 60, 600, true); compare(Tube.unfinished.length, 1); compare(Tube.progress(b), 1)
        const p = Store.profile
        Tube.load("other"); compare(Tube.history.length, 0)
        Tube.load(p); compare(Tube.history.length, 2); compare(Tube.watched("h1").position, 300)
        Tube.forget("h1"); compare(Tube.history.length, 1)
        for (let i = 0; i < 120; i++) Tube.remember({id: "n" + i}, 1, 2, false)
        compare(Tube.history.length, 100)
    }
}
