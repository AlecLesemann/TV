pragma Singleton
import QtQuick
import TV.System
import TV.Spotify

// What Soloist plays. Its events keep these values right, also when a phone is in control.
QtObject {
    id: root
    readonly property string name: Store.env("TVOS_SPOTIFY_NAME", "SmartTV")
    readonly property alias connected: soloist.connected
    readonly property alias installing: soloist.installing
    readonly property alias problem: soloist.problem
    readonly property alias refused: soloist.refused
    property bool known: false             // it has said whether it is signed in
    property bool paired: false
    property string device: name           // as Spotify's apps show it
    property var item: null                // as in Spot, or null
    property var context: null             // {uri, title}
    property string status: "idle"         // idle, playing, paused, buffering
    property bool shuffle: false
    property string repeat: "off"          // off, context, track
    property var upcoming: []
    property string quality
    property string notice                 // why something did not play
    readonly property bool playing: status === "playing" || status === "buffering"
    property real position: 0              // milliseconds, moves while playing
    property var _anchor: ({at: 0, when: 0, speed: 0})

    property Soloist soloist: Soloist { id: soloist; onReceived: e => root._event(e); onConnectedChanged: if (!connected) root._clear() }
    property Timer tick: Timer { interval: 500; repeat: true; running: root.playing; onTriggered: root._move() }
    function _move() { const a = _anchor; position = Math.max(0, Math.min(item && item.duration || 1e12, a.at + (Date.now() - a.when) * a.speed)) }
    function _clear() { known = false; status = "idle"; item = null; context = null; upcoming = [] }

    function start() { if (Spot.hasKeys) soloist.start(Store.folder, Spot.keys.player, name) }
    function stop() { soloist.stop(); _clear() }
    function unpair() { soloist.forget(); paired = false; _clear(); start() }
    function send(command, values) { soloist.send(Object.assign({command: command}, values || {})) }

    function _entity(e) {
        if (!e || !e.uri) return null
        const d = e.decorations || {}, name = x => x && x.decorations && x.decorations.identity && x.decorations.identity.name || "", id = u => (u || "").split(":").pop()
        const parent = d.parent && d.parent.entity, covers = d.visual_identity && d.visual_identity.cover || parent && parent.decorations && parent.decorations.visual_identity && parent.decorations.visual_identity.cover || []
        const cover = sizes => { for (const s of sizes) { const c = covers.find(c => c.size === s); if (c) return c.url } return covers.length ? covers[0].url : "" }
        const artists = (d.creators || []).map(a => ({id: id(a.uri), name: name(a)}))
        return {id: id(e.uri), uri: e.uri, kind: e.entity_type, title: name(e), subtitle: artists.map(a => a.name).join(", ") || name(parent), image: cover(["default", "large"]), large: cover(["xlarge", "large", "default"]), artists: artists,
                album: parent ? {id: id(parent.uri), uri: parent.uri, name: name(parent)} : null, duration: d.playback && d.playback.duration_ms || 0, explicit: !!(d.playback && (d.playback.content_ratings || []).includes("explicit"))}
    }
    function _event(e) {
        if (e.type === "auth_state") { paired = e.logged_in === true; known = true; if (e.device_name) device = e.device_name; if (paired) { send("get_state"); send("get_queue") } }
        if (e.type === "error") console.warn("soloist: " + e.message)
        if (e.type === "playback_state" || e.type === "track_changed") { const t = _entity(e.item); if (t) item = t; else if (e.type === "playback_state") item = null }
        if ((e.type === "playback_state" || e.type === "context_changed")) context = _entity(e.context)
        if (e.status && (e.type === "playback_state" || e.type === "playback_changed")) { _move(); status = e.status; if (!playing) _hold(position, 0) }
        if (e.options) { shuffle = e.options.shuffle === true; repeat = e.options.repeat || "off" }
        if (e.audio_quality) quality = ({low: "Low quality", normal: "Normal quality", high: "High quality", very_high: "Very high quality", lossless: "Lossless"})[e.audio_quality.tier] || ""
        const p = e.type === "position_sync" ? e.position || e : e.type === "playback_state" ? e.position : null
        if (p && p.position_ms !== undefined) _hold(p.position_ms, p.speed === undefined ? 1 : p.speed)
        else if (e.type === "track_changed") _hold(0, playing ? 1 : 0)
        if (e.type === "queue_changed") upcoming = (e.upcoming || []).map(q => _entity(q.item)).filter(Boolean)
    }
    function _hold(at, speed) { _anchor = {at: at, when: Date.now(), speed: speed}; _move() }

    // ---- Control ----

    function toggle() { send(playing ? "pause" : "play") }
    function pause() { if (playing) send("pause") }
    function next() { send("skip_next") }
    function previous() { if (position > 5000) seek(0); else send("skip_prev") }
    function seek(ms) { ms = Math.round(Math.max(0, Math.min(ms, item ? Math.max(0, item.duration - 1000) : ms))); _hold(ms, playing ? 1 : 0); send("seek", {position_ms: ms}) }
    function setShuffle(on) { shuffle = on; send("set_shuffle", {enabled: on}) }
    // One mode is switched off before the other is switched on.
    function setRepeat(mode) {
        repeat = mode
        if (mode === "track") { send("set_repeat_context", {enabled: false}); send("set_repeat_track", {enabled: true}) }
        else { send("set_repeat_track", {enabled: false}); send("set_repeat_context", {enabled: mode === "context"}) }
    }
    // A whole album, playlist, artist or show, or a single song.
    function play(uri, shuffled) {
        if (!connected || !paired) { notice = "Spotify's player is not ready yet."; return }
        notice = ""
        if (shuffled !== undefined) setShuffle(shuffled)
        send("play", {uri: uri})
    }
    // One song in its album or playlist, or in a list of songs. Only the Web API can start in the middle.
    function playIn(list, index, contextUri) {
        const t = list[index]
        if (!connected || !paired) { notice = "Spotify's player is not ready yet."; return }
        notice = ""
        // The API takes a limited number of songs, so a long list starts at the chosen one.
        const body = contextUri ? {context_uri: contextUri, offset: {uri: t.uri}} : {uris: list.slice(index, index + 100).map(x => x.uri)}
        _device(0, id => {
            if (!id) return send("play", {uri: t.uri})
            Spot.request("PUT", "me/player/play", {device_id: id}, body, (d, e) => { if (e) { console.warn("spotify play: " + e.status + " " + e.reason); send("play", {uri: t.uri}) } })
        })
    }
    // Spotify lists the player as a device once it is active.
    function _device(tries, callback) {
        Spot.request("GET", "me/player/devices", {}, null, (d, e) => {
            const mine = (d && d.devices || []).find(x => x.name === device && !x.is_restricted)
            if (mine) return callback(mine.id)
            if (e || tries > 2) return callback("")
            if (!tries) send("activate")
            const t = _later.createObject(root)
            t.triggered.connect(() => { t.destroy(); _device(tries + 1, callback) })
        })
    }
    property Component _later: Component { Timer { interval: 900; running: true } }
}
