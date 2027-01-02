import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Screensaver"
    readonly property string style: Settings.values["screensaver.style"] || "clock"
    Saver { id: known; visible: false; style: "clock" }          // for its list of styles
    property var photos: []
    property DBusService media: DBusService { service: "Media1"; onAvailableChanged: if (available) page.load() }
    function load() { media.json("Browse", ["cat:photos", 0, 12], (r, e) => { if (!e && r) photos = (r.items || []).filter(i => i.kind === "photo") }) }
    Component.onCompleted: load()

    Line { icon: "play"; kind: "plain"; title: "Try it now"; description: "Any button ends it"; onActivated: App.shell.call("ShowOverlay", ["screensaver"], App.report) }
    Choices {
        id: grid
        options: known.styles.map(s => ({id: s[0], name: s[1]}))
        current: page.style
        // Only still pictures: seventeen moving ones would be too much for a small computer.
        picture: Component { Saver { property var option: ({}); style: option.id || "clock"; preview: true; moving: false; photos: page.photos } }
        onChosen: id => Settings.set("screensaver.style", id)
    }
    Heading { note: true; text: page.style === "photos" && !page.photos.length ? "There are no photos on this TV yet, so the clock shows instead." : "" }
    Line { icon: "clock"; kind: "toggle"; title: "Show the clock"; description: "With the date and the weather, over any screensaver"; checked: Settings.values["screensaver.clock"] !== false; onToggled: next => Settings.set("screensaver.clock", next) }
    Line { icon: "moon"; kind: "toggle"; title: "Dimmer at night"; description: "From 9 in the evening until 7 in the morning"; checked: Settings.values["screensaver.dim_at_night"] === true; onToggled: next => Settings.set("screensaver.dim_at_night", next) }
}
