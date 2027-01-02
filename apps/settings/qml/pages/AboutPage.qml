import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    title: "About"
    property var info: ({})
    function load() { App.system.json("Info", [], (i, e) => { if (!e) info = i }) }
    function time(s) { return s < 3600 ? Math.floor(s / 60) + " minutes" : s < 86400 ? Math.floor(s / 3600) + " hours" : Math.floor(s / 86400) + " days" }
    // What belongs to this TV or this moment stays out of the copy.
    readonly property var kept: ["system.setup_complete", "system.seen_version", "family.used", "family.limits", "tools.rings", "tools.guest_wifi"]
    function drive(then) {
        App.media.json("Sources", [], (l, e) => {
            const usb = e ? [] : l.filter(s => s.kind === "usb" && s.available)
            if (!usb.length) App.ask("Plug in a USB drive", "Then try again. Nothing else on it is changed.", ["OK"])
            else if (usb.length === 1) then(usb[0].id)
            else App.choose("Which drive?", usb.map(s => s.name), -1, (i, o) => { if (o) then(usb[i].id) })
        })
    }
    function save(id) {
        const values = {}
        for (const k in Settings.values) if (kept.indexOf(k) < 0) values[k] = Settings.values[k]
        App.media.call("SaveSettings", [id, JSON.stringify({smarttv: 1, settings: values}, null, 1)], (r, e) => { if (e) App.report(r, e); else App.toast("Settings saved. You can take the drive out.", "floppy-disk") })
    }
    function restore(id) {
        App.media.call("LoadSettings", [id], (text, e) => {
            if (e) { App.report(text, e); return }
            let saved = null
            try { saved = JSON.parse(text) } catch (x) {}
            if (!saved || !saved.settings || typeof saved.settings !== "object") { App.report(null, {message: "That file can't be read."}); return }
            App.askAdult(() => App.ask("Restore the settings?", "They replace this profile's choices and the TV's own.", [{text: "Cancel"}, {text: "Restore", go: true}], (i, o) => {
                if (!o || !o.go) return
                // Settings that another version doesn't know are skipped.
                for (const k in saved.settings) if (kept.indexOf(k) < 0 && Settings.values[k] !== undefined && JSON.stringify(Settings.values[k]) !== JSON.stringify(saved.settings[k])) Settings.set(k, saved.settings[k], () => {})
                App.toast("Settings restored", "check-circle")
            }))
        })
    }
    Component.onCompleted: load()
    Connections { target: App.system; function onAvailableChanged() { page.load() } }
    Line { kind: "info"; icon: "television"; title: "SmartTV OS"; value: page.info.version ? "Version " + page.info.version : "" }
    Line { kind: "info"; icon: "desktop-tower"; title: "Computer"; value: page.info.model || "Unknown" }
    Line { kind: "info"; icon: "cpu"; title: "Processor"; value: page.info.cpu || "" }
    Line { kind: "info"; icon: "graphics-card"; title: "Graphics"; value: page.info.graphics || "" }
    Line { kind: "info"; icon: "memory"; title: "Memory"; value: page.info.memory ? Math.round(page.info.memory / 1073741824) + " GB" : "" }
    Line { kind: "info"; icon: "clock"; title: "On for"; value: page.info.uptime ? page.time(page.info.uptime) : "" }
    Line { icon: "sparkle"; title: "What’s new"; description: "The latest version in short"; onActivated: App.shell.call("ShowOverlay", ["whats-new"], App.report) }
    Heading { text: "Settings on a USB drive" }
    Line { icon: "floppy-disk"; kind: "plain"; title: "Save the settings"; description: "This profile's choices and the TV's own. No passwords or sign-ins."; onActivated: page.drive(id => page.save(id)) }
    Line { icon: "upload-simple"; kind: "plain"; title: "Restore the settings"; description: "From a copy made on this TV or another one"; onActivated: page.drive(id => page.restore(id)) }
    Heading { text: "Reset" }
    Line {
        icon: "arrow-counter-clockwise"
        danger: true
        kind: "plain"
        title: "Erase everything and start over"
        description: "Deletes all profiles, sign-ins, apps and settings on this TV."
        onActivated: App.askAdult(() => App.ask("Erase everything?", "This can't be undone. The TV restarts and starts like new. USB drives are not touched.", [{text: "Cancel"}, {text: "Erase and restart", go: true, danger: true}],
                                                (i, o) => { if (o && o.go) App.system.call("FactoryReset", ["erase"], App.report) }))
    }
}
