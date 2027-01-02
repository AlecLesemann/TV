pragma Singleton
import QtQuick
import TV.System

// Everything the shell knows about the rest of the system. Screens bind to this and never call services themselves.
// Each service may be missing or restart at any time; its part is then empty and fills in again.
QtObject {
    id: tv

    // --- Apps -------------------------------------------------------------------------------------------------
    property var apps: []
    property var progress: ({})                 // id: 0..1 while installing or updating
    property var waitingFor: ({})               // app id: id of the browser it opens after
    property string foreground: ""              // "" is the shell
    property string launching: ""               // id shown on the launch screen
    readonly property var visibleApps: apps.filter(a => !a.hidden && a.kind !== "runtime" && a.allowed !== false && allowed(a.id))
    readonly property var hiddenApps: Settings.values["home.hidden_apps"] || []   // off the home screen, still on the Apps page and in search
    readonly property var installed: ordered(visibleApps.filter(a => a.installed))
    readonly property var available: visibleApps.filter(a => !a.installed)
    readonly property var running: visibleApps.filter(a => a.state === "running" || a.state === "starting")
    readonly property var recentApps: installed.filter(a => a.last_opened > 0)
                                               .sort((a, b) => b.last_opened - a.last_opened).slice(0, 10)
    signal openRequested(var app, var options)   // needs a question first; the main window asks it
    signal launchFailed(string id, string name, string reason)
    signal toast(string message, string icon)

    readonly property var homeApps: installed.filter(a => hiddenApps.indexOf(a.id) < 0)

    function app(id) { return apps.find(a => a.id === id) || null }
    function allowed(id) {
        const list = profile && profile.allowed_apps
        return !Array.isArray(list) || list.indexOf(id) >= 0
    }
    function ordered(list) {
        const order = Settings.values["home.app_order"] || []
        const rank = a => { const i = order.indexOf(a.id); return i < 0 ? order.length : i }
        return list.map((a, i) => [rank(a), i, a]).sort((x, y) => x[0] - y[0] || x[1] - y[1]).map(x => x[2])
    }
    function open(id, options) {
        const a = app(id)
        if (a && (!a.installed || a.needs)) { openRequested(a, options || {}); return }
        launch(id, options)
    }
    function launch(id, options) {
        launching = id
        appsService.call("Launch", [id, options || {}], (r, error) => {
            if (!error) return
            if (launching === id) launching = ""
            if (foreground === id) return       // it opened after all
            const name = (app(id) || {name: id}).name
            launchFailed(id, name, error.name === "Denied" ? name + " isn't allowed for this profile."
                       : error.name === "Unavailable" ? "The app service isn't running. Try again in a moment."
                       : error.message || "It could not be opened.")
        })
    }
    function goHome() { if (foreground !== "") appsService.call("GoHome") }
    function closeApp(id) { appsService.call("Close", [id], (r, e) => { if (e) toast(e.message, "warning") }) }
    function install(id) { _setProgress(id, 0); appsService.call("Install", [id], (r, e) => _started(id, e)) }
    function update(id) { _setProgress(id, 0); appsService.call("Update", [id], (r, e) => _started(id, e)) }
    function uninstall(id) { appsService.call("Uninstall", [id], (r, e) => { if (e) toast(e.message, "warning") }) }
    function saveOrder(ids) { Settings.set("home.app_order", ids) }
    // What a tile shows: 0 to 1, or -1 when nothing is being downloaded for the app.
    function progressOf(id) {
        const p = progress[id] !== undefined ? progress[id] : progress[waitingFor[id]]
        return p === undefined ? -1 : p
    }
    readonly property string downloadText: {
        const ids = Object.keys(progress)
        if (!ids.length) return ""
        const a = app(ids[0])
        return ids.length > 1 ? "Downloading " + ids.length + " apps" : (a ? a.name : "Download") + ", " + Math.round(progress[ids[0]] * 100) + "%"
    }
    function _started(id, error) {
        if (!error) return
        _setProgress(id, undefined)
        toast(error.message || "The install could not start.", "warning")
    }
    function _setProgress(id, value) {
        const next = Object.assign({}, progress)
        if (value === undefined) delete next[id]; else next[id] = value
        progress = next
    }
    function reloadApps() { appsService.json("List", [], (list, e) => { if (!e && list) apps = list }) }

    property DBusService appsService: DBusService {
        service: "Apps1"
        onAvailableChanged: if (available) tv.reloadApps(); else { tv.progress = {}; tv.launching = "" }
        onPropsChanged: if (props.Foreground !== undefined) tv.foreground = props.Foreground
        onSignalReceived: (name, args) => {
            if (name === "AppsChanged") {
                tv.reloadApps()
            } else if (name === "ForegroundChanged") {
                tv.foreground = args[0]
                if (args[0] !== "" ) tv.launching = ""
            } else if (name === "StateChanged") {
                tv.apps = tv.apps.map(a => a.id === args[0] ? Object.assign({}, a, {state: args[1]}) : a)
                if ((args[1] === "stopped" || args[1] === "crashed") && tv.launching === args[0]) tv.launching = ""
                if (args[1] === "crashed")
                    tv.toast(((tv.app(args[0]) || {}).name || "The app") + " stopped unexpectedly", "warning")
            } else if (name === "InstallProgress") {
                const n = (tv.app(args[0]) || {name: args[0]}).name
                if (args[1] >= 0 && args[1] < 100) { tv._setProgress(args[0], args[1] / 100); return }
                tv._setProgress(args[0], undefined)
                tv.toast(args[1] < 0 ? n + " could not be installed. " + (args[2] || "") : n + " is ready",
                         args[1] < 0 ? "warning" : "check-circle")
                tv.reloadApps()
            }
        }
    }

    // --- Media ------------------------------------------------------------------------------------------------
    property var continueWatching: []
    property var recentMedia: []
    property var suggested: []                  // library items not started yet
    property var photos: []
    readonly property bool mediaAvailable: mediaService.available

    function openMedia(item) {
        if (item.playable === false || item.kind === "folder" || item.kind === "show" || item.kind === "season" || item.kind === "album")
            open(item.app || "media", {media: item.id})
        else
            open(item.app || "player", {media: item.id})
    }
    function mediaIcon(item) {
        return ({track: "music-note", album: "vinyl-record", photo: "image", folder: "folder", show: "television",
                 episode: "television"})[item.kind] || "film-strip"
    }
    function reloadHistory() {
        mediaService.json("ContinueWatching", [12], (r, e) => { if (!e) continueWatching = r || [] })
        mediaService.json("Recent", [16], (r, e) => { if (!e) recentMedia = r || [] })
    }
    function reloadLibrary() {
        mediaService.json("Browse", ["", 0, 40], (r, e) => {
            if (e || !r) return
            const found = [], pictures = []
            const take = items => {
                for (const i of items)
                    (i.kind === "photo" ? pictures : i.kind === "folder" ? [] : found).push(i)
                suggested = found.filter(i => !i.position_ms && !i.last_played).slice(0, 16)
                photos = pictures
            }
            take(r.items || [])
            for (const f of (r.items || []).filter(i => i.kind === "folder").slice(0, 6))
                mediaService.json("Browse", [f.id, 0, 24], (inner, err) => { if (!err && inner) take(inner.items || []) })
        })
    }
    property DBusService mediaService: DBusService {
        service: "Media1"
        onAvailableChanged: if (available) { tv.reloadHistory(); tv.reloadLibrary() }
        onSignalReceived: name => {
            if (name === "HistoryChanged") tv.reloadHistory()
            else if (name === "LibraryChanged" || name === "SourcesChanged") libraryDelay.restart()
        }
    }
    property Timer libraryDelay: Timer { interval: 1500; onTriggered: { tv.reloadLibrary(); tv.reloadHistory() } }

    // --- Search -----------------------------------------------------------------------------------------------
    // Calls back once for each provider that answers, with everything found so far.
    property int _searchId: 0
    function search(query, callback) {
        const id = ++_searchId
        let results = []
        const add = (r, e) => {
            if (id !== _searchId || e || !r) return
            results = results.concat(r.filter(x => x.provider !== "apps" || allowed(x.id)))
            callback(results.slice().sort((a, b) => (b.score || 0) - (a.score || 0)))
        }
        if (!query) { callback([]); return }
        appsService.json("Search", [query, 12], add)
        mediaService.json("Search", [query, 24], add)
    }

    // --- Profiles ---------------------------------------------------------------------------------------------
    property var profiles: []
    property string activeProfile: ""
    readonly property var profile: profiles.find(p => p.id === activeProfile) || profiles[0] || null
    signal profileSwitched()

    function reloadProfiles() { profilesService.json("List", [], (list, e) => { if (!e && list) profiles = list }) }
    function activate(id, pin, callback) { profilesService.call("Activate", [id, pin || ""], (r, e) => callback(e)) }
    function createProfile(p, callback) { profilesService.call("Create", [p], callback) }
    function updateProfile(id, changes, callback) { profilesService.call("Update", [id, changes], (r, e) => callback && callback(e)) }
    function checkPin(id, pin, callback) { profilesService.call("CheckPin", [id, pin], callback) }
    // The profile whose PIN protects settings and installs: the active one, unless it is a child's.
    readonly property var guardian: {
        const withPin = profiles.filter(p => p.has_pin && !p.kids)
        return withPin.find(p => p.id === activeProfile) || withPin[0] || null
    }
    property DBusService profilesService: DBusService {
        service: "Profiles1"
        onAvailableChanged: if (available) tv.reloadProfiles()
        onPropsChanged: if (props.Active) tv.activeProfile = props.Active
        onSignalReceived: (name, args) => {
            if (name === "ProfilesChanged") tv.reloadProfiles()
            else if (name === "ActiveChanged") {
                tv.activeProfile = args[0]
                tv.reloadProfiles(); tv.reloadApps(); tv.reloadHistory()
                tv.profileSwitched()
            }
        }
    }

    // --- Sound ------------------------------------------------------------------------------------------------
    property int volume: 0
    property bool muted: false
    property var sinks: []
    readonly property bool audioAvailable: audioService.available
    signal volumeTouched()
    property real _ownChange: 0                 // the slider that changed it already shows the volume
    function setVolume(v) { volume = v; _ownChange = Date.now(); audioService.call("SetVolume", [v]) }
    function toggleMute() { audioService.call("ToggleMute") }
    function setSink(id) { audioService.call("SetDefault", [id], () => reloadSinks()) }
    function reloadSinks() { audioService.json("List", [], (r, e) => { if (!e) sinks = r || [] }) }
    property DBusService audioService: DBusService {
        service: "Audio1"
        onPropsChanged: {
            if (props.Volume !== undefined) tv.volume = props.Volume
            if (props.Muted !== undefined) tv.muted = props.Muted
        }
        onAvailableChanged: if (available) tv.reloadSinks()
        onSignalReceived: (name, args) => {
            if (name !== "VolumeChanged") return
            tv.volume = args[0]; tv.muted = args[1]
            if (Date.now() - tv._ownChange > 700) tv.volumeTouched()
        }
    }

    // --- Network and Bluetooth --------------------------------------------------------------------------------
    property var network: ({state: "offline", kind: "none"})
    property var networks: []
    signal wifiFailed(string ssid, string reason)
    readonly property string networkIcon: network.kind === "ethernet" ? (network.state === "online" ? "network" : "network-x")
        : network.kind !== "wifi" ? "wifi-slash"
        : network.state !== "online" ? "wifi-x" : network.strength > 66 ? "wifi-high" : network.strength > 33 ? "wifi-medium" : "wifi-low"
    readonly property string networkText: network.state === "offline" ? "Not connected"
        : (network.kind === "wifi" ? network.ssid || "Wi-Fi" : "Wired") + (network.state === "limited" ? ", no internet" : "")
    function scanWifi() { networkService.call("Scan", [], () => {}); reloadNetworks() }
    function reloadNetworks() { networkService.json("Networks", [], (r, e) => { if (!e) networks = r || [] }) }
    function connectWifi(ssid, password, callback) { networkService.call("Connect", [ssid, password || ""], (r, e) => callback(e)) }
    property DBusService networkService: DBusService {
        service: "Network1"
        onAvailableChanged: if (available) json("Status", [], (r, e) => { if (!e && r) tv.network = r })
        onSignalReceived: (name, args) => {
            if (name === "StatusChanged") { try { tv.network = JSON.parse(args[0]) } catch (e) {} }
            else if (name === "NetworksChanged") tv.reloadNetworks()
            else if (name === "ConnectFailed") tv.wifiFailed(args[0], args[1])
        }
    }
    property var bluetooth: []
    property DBusService bluetoothService: DBusService {
        service: "Bluetooth1"
        function reload() { json("Devices", [], (r, e) => { if (!e) tv.bluetooth = r || [] }) }
        onAvailableChanged: if (available) reload()
        onSignalReceived: name => { if (name === "DevicesChanged") reload() }
    }

    // --- Power ------------------------------------------------------------------------------------------------
    property bool idle: false
    property int sleepTimer: 0
    function sleep() { powerService.call("Sleep", [], (r, e) => _powerError(e)) }
    function restart() { powerService.call("Restart", [], (r, e) => _powerError(e)) }
    function powerOff() { powerService.call("PowerOff", [], (r, e) => _powerError(e)) }
    function setSleepTimer(minutes) {
        powerService.call("SetSleepTimer", [minutes], (r, e) => { if (e) _powerError(e); else sleepTimer = minutes })
    }
    function sleepAfterVideo() { powerService.call("SleepAfterVideo", [true], (r, e) => { if (e) _powerError(e); else sleepTimer = -1 }) }
    function _powerError(e) { if (e) toast(e.message || "That didn't work.", "warning") }
    property DBusService powerService: DBusService {
        service: "Power1"
        onSignalReceived: (name, args) => { if (name === "IdleChanged") tv.idle = args[0] }
        onPropsChanged: if (props.SleepTimer !== undefined) tv.sleepTimer = props.SleepTimer
        onAvailableChanged: tv.idle = false
    }
}
