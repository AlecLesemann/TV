import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Background"
    readonly property string kind: Settings.values["background.kind"] || "design"
    readonly property var times: [["auto", "Follows the clock"], ["sunrise", "Sunrise"], ["day", "Day"], ["sunset", "Sunset"], ["night", "Night"]]
    function use(kind, key, value) { if (key) Settings.set(key, value); if (kind !== Settings.values["background.kind"]) Settings.set("background.kind", kind) }
    Background { id: known; visible: false; kind: "design" }        // for its lists of scenes, colours and blends
    PictureOfDay { id: day; active: page.kind === "potd" }
    property DBusService media: DBusService { service: "Media1" }

    Line { icon: "sparkle"; kind: "plain"; title: "From the design"; description: "Soft light in the colours of what you have selected"; value: page.kind === "design" ? "On" : ""; onActivated: page.use("design") }
    Line {
        icon: "image"; title: "My photo"
        description: "From the photos on this TV, a USB drive or your network"
        value: page.kind === "photo" ? "On" : ""
        onActivated: App.stack.push(photos)
        Component { id: photos; PhotoPicker { onPicked: path => { page.use("photo", "background.photo", path); App.stack.pop() } } }
    }
    Line {
        icon: "globe"; kind: "plain"; title: "Picture of the day"
        description: page.kind !== "potd" ? "A new one from Wikipedia every day" : day.title ? day.title + ". " + day.credit : day.failed ? "Wikipedia didn't answer. The TV keeps trying." : "Looking for today's picture"
        value: page.kind === "potd" ? "On" : ""
        onActivated: page.use("potd")
    }
    Line { enabled: page.kind !== "design"; icon: "sun"; kind: "slider"; title: "Brightness"; description: "Darker backgrounds make words easier to read"; from: 20; to: 100; step: 10; number: Settings.values["background.brightness"]; onMoved: next => Settings.set("background.brightness", next) }
    Heading { text: "Scenes" }
    Choices {
        options: known.scenes.map(s => ({id: s[0], name: s[1]}))
        current: page.kind === "scene" && !known.daily ? Settings.values["background.scene"] : ""
        picture: Component { Background { property var option: ({}); kind: "scene"; scene: option.id || "mountains"; brightness: 1 } }
        onChosen: id => { Settings.set("background.daily", false); page.use("scene", "background.scene", id) }
    }
    Line { icon: "clock"; title: "Time of day in the scene"; value: (page.times.find(t => t[0] === Settings.values["background.time"]) || page.times[0])[1]
           onActivated: App.choose("Time of day in the scene", page.times.map(t => ({text: t[1], v: t[0]})), page.times.findIndex(t => t[0] === Settings.values["background.time"]), (i, o) => { if (o) Settings.set("background.time", o.v) }) }
    Line { icon: "shuffle"; kind: "toggle"; title: "A new scene every day"; checked: known.daily && page.kind === "scene"; onToggled: next => { Settings.set("background.daily", next); if (next) page.use("scene") } }
    Heading { text: "Colour blends" }
    Choices {
        columns: 4
        options: Object.keys(known.blends).map(b => ({id: b, name: known.blends[b][0]}))
        current: page.kind === "blend" ? Settings.values["background.blend"] : ""
        picture: Component { Background { property var option: ({}); kind: "blend"; blend: option.id || "dusk"; brightness: 1 } }
        onChosen: id => page.use("blend", "background.blend", id)
    }
    Heading { text: "Plain colours" }
    Choices {
        columns: 4
        options: known.colors.map(c => ({id: c[1], name: c[0]}))
        current: page.kind === "color" ? Settings.values["background.color"] : ""
        picture: Component { Rectangle { property var option: ({}); color: option.id || "black" } }
        onChosen: id => page.use("color", "background.color", id)
    }
}
