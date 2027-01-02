import QtQuick
import TV.System
import TV.UI

// Questions around apps: menu, install, browser terms, PIN, removal, failures.
Item {
    id: root
    anchors.fill: parent
    z: 1100
    property bool busy: dialog.opened || pin.opened
    signal details(var app)
    signal moveRequested(string id)
    property var _app: null
    property var _then: null
    property var _afterInstall: ({})            // app id: function to run when it is installed

    function showDetails(app) { details(app) }
    property string _failed: ""                 // the app the failure message on screen is about
    function problem(name, reason, id) { _ask(name + " didn't open", reason, [{text: "OK"}]); _failed = id || "" }
    function _opened(id) { if (id && id === _failed && dialog.opened) { _failed = ""; dialog.close() } }

    // Open an app that is not installed yet, or that needs the browser first.
    function begin(app, options) {
        if (!app.installed) { details(app); return }
        if (app.needs) { needs(app, () => Tv.launch(app.id, options)); return }
        Tv.launch(app.id, options)
    }
    function install(app) {
        guard("parental.require_pin_for_install", () => {
            if (app.needs) needs(app, () => {})
            Tv.install(app.id)
        })
    }
    // Google's terms have to be accepted by the viewer before the browser is downloaded.
    function needs(app, then) {
        const runtime = Tv.app(app.needs)
        if (!runtime) { problem(app.name, "It needs a browser that isn't available on this TV."); return }
        if (runtime.installed) { then(); return }
        if (Tv.progress[runtime.id] !== undefined) { _wait(app, runtime, then); return }
        const terms = runtime.terms || {}
        _ask(app.name + " needs " + runtime.name,
             runtime.name + " is downloaded from its maker and kept up to date. By continuing you accept the "
             + (terms.name || "terms of " + runtime.name) + (terms.url ? ", which you can read on your phone or computer at " + terms.url : "") + ".",
             [{text: "Accept and download", icon: "download-simple"}, {text: "Not now"}],
             i => { if (i === 0) { Tv.install(runtime.id); _wait(app, runtime, then) } })
    }
    function _wait(app, runtime, then) {
        Tv.waitingFor = Object.assign({}, Tv.waitingFor, {[app.id]: runtime.id})
        _afterInstall[runtime.id] = then
        Tv.toast("Downloading " + runtime.name, "download-simple")
    }
    Connections {
        target: Tv
        function onForegroundChanged() { root._opened(Tv.foreground) }
        function onLaunchingChanged() { root._opened(Tv.launching) }
        function onAppsChanged() {
            for (const id of Object.keys(root._afterInstall)) {
                const a = Tv.app(id)
                if (a && a.installed && Tv.progress[id] === undefined) {
                    const then = root._afterInstall[id]
                    delete root._afterInstall[id]
                    then()
                }
            }
        }
    }

    function menu(app, canMove) {
        const o = []
        const add = (text, icon, run, extra) => o.push(Object.assign({text: text, icon: icon, run: run}, extra || {}))
        if (app.installed) add("Open", "play", () => Tv.open(app.id))
        if (app.state === "running") add("Close app", "x", () => Tv.closeApp(app.id))
        if (app.installed && canMove) add("Move", "arrows-left-right", () => root.moveRequested(app.id))
        if (app.installed && canMove) add("Hide from Home", "eye-slash", () => {
            Settings.set("home.hidden_apps", Tv.hiddenApps.concat([app.id]))
            Tv.toast(app.name + " is still on the Apps page", "eye-slash")
        })
        if (app.update_available) add("Update", "arrow-clockwise", () => Tv.update(app.id))
        add("Details", "info", () => root.details(app))
        if (app.installed && app.removable !== false) add("Remove", "trash", () => remove(app), {danger: true})
        _ask(app.name, "", o, i => o[i].run())
    }
    function remove(app) {
        guard("parental.require_pin_for_install", () =>
            _ask("Remove " + app.name + "?", "Its sign-in and saved data on this TV are deleted too.",
                 [{text: "Remove", danger: true}, {text: "Keep"}], i => { if (i === 0) Tv.uninstall(app.id) }, 1))
    }
    // Runs `then` at once, or after the PIN when the setting asks for one and somebody has a PIN.
    function guard(setting, then) {
        const kids = Tv.profile && Tv.profile.kids
        if (!Tv.guardian || (!kids && Settings.values[setting] !== true)) { then(); return }
        _then = then
        pin.ask("Enter " + Tv.guardian.name + "'s PIN")
    }
    function _ask(title, message, options, then, initial) {
        _failed = ""
        dialog.then = then || null
        dialog.ask(title, message, options, initial || 0)
    }

    Dialog {
        id: dialog
        property var then: null
        onChosen: index => { const t = then; then = null; if (t) t(index) }
    }
    PinEntry {
        id: pin
        onEntered: value => Tv.checkPin(Tv.guardian.id, value, (ok, error) => {
            if (error) fail(error.message || "Try again in a moment")
            else if (!ok) fail("That PIN isn't right")
            else { succeed(); const t = root._then; root._then = null; if (t) t() }
        })
    }
}
