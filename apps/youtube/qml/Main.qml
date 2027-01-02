import QtQuick
import TV.System
import TV.UI
import TV.YouTube

// Launched with nothing, or with {"url": a youtube.com address} for a video, a channel or a search.
// Videos open in the app "youtube-player", a page of ours in the browser runtime: see README.md.
TvWindow {
    id: root
    title: "YouTube"
    color: Look.tv ? Look.bg : Theme.bg
    property bool watching: false          // the player is in front
    property var queue: []
    property int index: -1
    readonly property var current: queue[index] || null
    property bool captions: false
    property var _options: null
    readonly property bool usable: Tube.ready && Tube.hasClient && Tube.signedIn

    onUsableChanged: if (usable && _options) { const o = _options; _options = null; openOptions(o) }

    Loader {
        id: screen
        anchors.fill: parent
        focus: true
        sourceComponent: !Tube.ready ? null : !Tube.hasClient ? setup : !Tube.signedIn ? signIn : browse
        onLoaded: item.forceActiveFocus()
    }
    Spinner { anchors.centerIn: parent; visible: !Tube.ready }
    Component { id: setup; SetupPage { onLeave: root.exit() } }
    Component { id: signIn; SignInPage { onLeave: root.exit() } }
    Component {
        id: browse
        PageStack {
            id: stack
            property Item sections: null
            function openSection(name, text) { while (depth > 1) pop(); sections.show(name, text) }
            initial: Component { Sections { app: root; Component.onCompleted: stack.sections = this } }
            onExitRequested: root.exit()
        }
    }
    Component { id: listPage; ListPage { app: root } }
    Component { id: keyPage; KeyPage { onDone: screen.item.pop() } }
    function askForKey() { screen.item.push(keyPage) }

    // ---- Opening things ----

    function open(item, list) {
        if (item.kind !== "video") { screen.item.push(listPage, {item: item}); return }
        const videos = (list || [item]).filter(i => i.kind === "video")
        play(videos, Math.max(0, videos.findIndex(i => i.id === item.id)))
    }
    function play(list, i, restart) {
        queue = list
        index = i
        const v = current, seen = Tube.watched(v.id)
        const start = !restart && seen && !seen.ended && seen.position > 20 && seen.position < seen.duration * 0.95 ? seen.position : 0
        link.send({type: "play", video: {id: v.id, title: v.title, channel: v.channelId ? v.channel : "", hasPrevious: i > 0, by: [v.channel, v.live ? "" : v.views ? Tube.count(v.views) + " views" : "", v.published && !v.live ? Tube.ago(v.published) : ""].filter(Boolean).join(" · "),
                                         start: start, live: v.live === true, hasNext: i < list.length - 1, captions: captions, likes: Tube.account.likes === true, look: Look.tv ? "tube" : ""}})
        if (!watching) showPlayer()
    }
    // What the player shows below the video. The API has no related videos, so: the rest of the list, and the channel's.
    property var below: []
    function sendMore() {
        const v = current, next = queue.slice(index + 1, index + 21)
        let description = "", fromChannel = [], liked = false, left = 3
        const ready = () => {
            if (--left || !root.current || root.current.id !== v.id) return
            below = [{title: "Up next", items: next}, {title: "More from " + v.channel, items: fromChannel}].filter(r => r.items.length)
            link.send({type: "more", id: v.id, description: description, liked: liked, comments: v.comments ? Tube.count(v.comments) : "", rows: below.map(r => ({title: r.title, items: r.items.map(i => ({title: i.title, image: i.image, length: i.live ? "Live" : i.seconds ? Tube.clock(i.seconds) : ""}))}))})
        }
        Tube.description(v.id, (text, e) => { description = e ? e.message : text; ready() })
        if (Tube.account.likes) Tube.rating(v.id, on => { liked = on; ready() }); else ready()
        if (v.channelId) Tube.playlist(Tube.uploads(v.channelId), "", (items, e) => { fromChannel = items.filter(i => i.id !== v.id).slice(0, 20); ready() }); else ready()
    }
    function like(id, on) {
        Tube.rate(id, on, e => link.send({type: "liked", id: id, on: e ? !on : on, problem: e ? e.message : "", again: !!e && e.reason === "insufficientPermissions"}))
    }
    function sendComments(id, parent, page) {
        const take = (items, e, next) => link.send({type: "comments", id: id, parent: parent, page: page, items: items, next: next, problem: e ? e.message : ""})
        if (parent) Tube.replies(parent, page, take); else Tube.comments(id, page, take)
    }
    function showPlayer() {
        closePlayer.stop()
        apps.json("Get", ["youtube-player"], (app, e) => {
            // A browser left on another page, after signing in, has to come back to ours.
            const elsewhere = !e && app.state === "running" && !link.connected
            apps.call("Launch", ["youtube-player", elsewhere ? {url: link.address} : {}], (r, e) => {
                if (!e) { watching = true; return }
                if (e.name === "NotSupported") offerBrowser()
                else problem.ask("The player did not open", e.message, ["OK"])
            })
        })
    }
    function returned() { watching = false; Tube.saveNow(); closePlayer.restart() }
    // The browser waits, frozen, so that the next video starts at once. After a minute its memory is worth more.
    Timer { id: closePlayer; interval: 60000; onTriggered: if (!root.watching) apps.call("Close", ["youtube-player"]) }
    function menu(item, list) {
        const seen = Tube.watched(item.id), o = [{text: seen && !seen.ended ? "Resume" : "Play", icon: "play", run: () => open(item, list)}]
        if (seen) o.push({text: "Play from the start", icon: "arrow-counter-clockwise", run: () => { const v = list.filter(i => i.kind === "video"); play(v, Math.max(0, v.findIndex(i => i.id === item.id)), true) }})
        if (item.channelId) o.push({text: "Go to " + item.channel, icon: "user", run: () => screen.item.push(listPage, {item: {id: item.channelId, kind: "channel", title: item.channel, image: ""}})})
        if (seen) o.push({text: "Remove from this TV's history", icon: "trash", run: () => Tube.forget(item.id)})
        choices.ask(item.title, Tube.caption(item), o)
    }
    function signInToPlayer() {
        link.send({type: "signin", url: "https://accounts.google.com/ServiceLogin?service=youtube&continue=" + encodeURIComponent("https://www.youtube.com/")})
        showPlayer()
    }
    function openOptions(o) {
        if (!usable) { _options = o; return }
        const m = /^https:\/\/(?:[a-z]+\.)?(?:youtube\.com|youtu\.be)\/([^?#]*)(?:\?([^#]*))?/.exec(o.url || "")
        if (!m) return
        const q = {}
        for (const part of (m[2] || "").split("&")) { const at = part.indexOf("="); if (at > 0) q[part.slice(0, at)] = decodeURIComponent(part.slice(at + 1).replace(/\+/g, " ")) }
        const id = q.v || (o.url.includes("youtu.be/") ? m[1] : (/^(?:shorts|live|embed)\/([\w-]+)/.exec(m[1]) || [])[1])
        if (q.search_query) screen.item.openSection("search", q.search_query)
        else if (id) Tube.details([id], (v, e) => { if (v.length) open(v[0], v); else problem.ask("This video can't be opened", e ? e.message : "It was removed or is private.", ["OK"]) })
    }
    function exit() {
        Tube.saveNow()
        apps.call("Close", ["youtube-player"], () => Qt.quit())
        quitAnyway.start()
    }
    Timer { id: quitAnyway; interval: 1500; onTriggered: Qt.quit() }

    // ---- The player ----

    DBusService { id: power; service: "Power1" }
    function playNext() { if (index < queue.length - 1) play(queue, index + 1); else back() }

    PlayerLink {
        id: link
        onReceived: e => {
            if (e.type === "progress" && root.current && e.id === root.current.id) { if (!root.current.live) Tube.remember(root.current, e.position, e.duration, e.ended === true) }
            else if (e.type === "ended") {
                // The viewer may have chosen to let the TV sleep now.
                const index = root.index
                power.call("VideoEnded", [], (sleeping, error) => { if (root.watching && root.index === index) { if (!error && sleeping) root.back(); else root.playNext() } })
            } else if (e.type === "next") {
                root.playNext()
            } else if (e.type === "captions") root.captions = e.on
            else if (e.type === "left") root.back()
            else if (e.type === "more") { if (root.current && e.id === root.current.id) root.sendMore() }
            else if (e.type === "like") root.like(e.id, e.on)
            else if (e.type === "comments") root.sendComments(e.id, e.parent, e.page)
            else if (e.type === "again") { root.back(); Tube.signOut() }
            else if (e.type === "previous") { if (root.index > 0) root.play(root.queue, root.index - 1) }
            else if (e.type === "open") { const r = root.below[e.row]; if (r && r.items[e.index] && root.current && e.id === root.current.id) root.play(r.items, e.index) }
            else if (e.type === "channel") { const v = root.current; root.back(); if (v && v.channelId) screen.item.push(listPage, {item: {id: v.channelId, kind: "channel", title: v.channel, image: ""}}) }
            else if (e.type === "quality") console.info("youtube player: " + e.quality + " on a screen of " + e.screen + ", time zone " + e.zone)
            else if (e.type === "menu") console.info("youtube player, quality menu: " + e.step + "; buttons: " + e.buttons)
            else if (e.type === "stalled" || e.type === "playing") {
                const r = e.requests || []; delete e.requests
                console.info("youtube player: " + JSON.stringify(e))
                if (r.length) console.info("youtube player, failed requests: " + r.join(", "))
            }
            else if (e.type === "website") root.openWebsite(e.id)
            else if (e.type === "signin") root.signInToPlayer()
        }
    }
    function back() { send({type: "stop"}); apps.call("Launch", ["youtube", {}], () => root.returned()) }
    function send(c) { link.send(c) }
    function openWebsite(id) {
        const launch = () => apps.call("Launch", ["youtube-web", {url: "https://www.youtube.com/watch?v=" + id}], (r, e) => { if (e) { back(); problem.ask("The website did not open", e.message, ["OK"]) } else returned() })
        apps.json("Get", ["youtube-web"], (a, e) => { if (!e && !a.installed) apps.call("Install", ["youtube-web"], () => launch()); else launch() })
    }

    // The browser comes from Google, and its terms must be accepted first.
    property int installing: -1
    function offerBrowser() {
        apps.json("Get", ["chrome"], (c, e) => {
            const terms = c && c.terms || {name: "its terms", url: ""}
            browser.ask("Videos need Google Chrome", "YouTube's player runs in it. It is downloaded from Google. By installing it you accept the " + terms.name + ".\n" + terms.url, [{text: "Accept and install", icon: "download-simple"}, "Not now"])
        })
    }
    Dialog {
        id: browser
        onChosen: i => { if (i === 0) { root.installing = 0; apps.call("Install", ["chrome"], (r, e) => { if (e) { root.installing = -1; problem.ask("Chrome could not be installed", e.message, ["OK"]) } }) } }
    }
    Dialog { id: problem }
    Dialog { id: choices; onChosen: (i, o) => o.run() }
    Rectangle {
        visible: root.installing >= 0
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: Theme.marginY }
        width: note.implicitWidth + 64; height: 80; radius: Theme.pill(80)
        color: Theme.bgRaised
        border { width: 1; color: Theme.line }
        TvText { id: note; anchors.centerIn: parent; text: "Installing Google Chrome, " + root.installing + "%" }
    }

    DBusService {
        id: apps
        service: "Apps1"
        onSignalReceived: (name, args) => {
            if (name === "OptionsReceived" && args[0] === "youtube") { try { root.openOptions(JSON.parse(args[1])) } catch (e) { console.warn("options:", e) } }
            else if (name === "ForegroundChanged" && args[0] !== "youtube-player") { if (root.watching) root.returned() }
            else if (name === "StateChanged" && args[0] === "youtube-player" && args[1] === "crashed") { root.returned(); problem.ask("The player stopped", "Try the video again.", ["OK"]) }
            else if (name === "InstallProgress" && args[0] === "chrome") {
                if (args[1] < 0) { root.installing = -1; problem.ask("Chrome could not be installed", args[2] || "Check the internet connection.", ["OK"]) }
                else if (args[1] >= 100) { if (root.installing >= 0 && root.current) root.play(root.queue, root.index); root.installing = -1 }
                else root.installing = args[1]
            }
        }
    }
    Component.onCompleted: {
        const at = Application.arguments.indexOf("--options")
        if (at < 0) return
        try { openOptions(JSON.parse(Application.arguments[at + 1])) } catch (e) { console.warn("--options:", e) }
    }
}
