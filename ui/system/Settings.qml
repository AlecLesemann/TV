pragma Singleton
import QtQuick

// Live view of Settings1. Bind to Settings.values["key"]; it has the defaults until the service answers.
// Settings.set("key", value) takes a plain value.
QtObject {
    id: root
    property var values: SettingsDefaults.values
    readonly property bool available: service.available
    property bool loaded: false          // the stored values have arrived at least once

    function set(key, value, callback) {
        const next = Object.assign({}, values)
        next[key] = value
        values = next
        service.call("Set", [key, JSON.stringify(value)], (result, error) => {
            if (error) {
                console.warn("Settings.set", key, error.name, error.message)
                reload()
            }
            if (callback)
                callback(error)
        })
    }
    function reset(key) { set(key, SettingsDefaults.values[key]) }
    function reload() {
        service.json("GetAll", [""], (all, error) => {
            if (!error && all) {
                values = Object.assign({}, SettingsDefaults.values, all)
                loaded = true
            }
        })
    }

    property KeySound keySound: KeySound { enabled: root.values["audio.button_sounds"] === true }

    property DBusService service: DBusService {
        service: "Settings1"
        onAvailableChanged: if (available) root.reload()
        onSignalReceived: (name, args) => {
            if (name !== "Changed")
                return
            const next = Object.assign({}, root.values)
            try { next[args[0]] = JSON.parse(args[1]) } catch (e) { return }
            root.values = next
        }
    }
    // Profile-scoped values change with the profile.
    property DBusService profiles: DBusService {
        service: "Profiles1"
        onSignalReceived: (name) => { if (name === "ActiveChanged") root.reload() }
    }
}
