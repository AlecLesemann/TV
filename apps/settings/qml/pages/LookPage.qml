import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

// How the TV looks: design, home screen layout, details and background. All of it is kept per profile.
SettingsPage {
    id: page
    title: "Design"
    subtitle: App.profile ? "For " + App.profile.name + "'s profile" : ""
    readonly property var accents: [["auto", "From the design"], ["#ff9a5a", "Orange"], ["#ffc94a", "Yellow"], ["#8fd16a", "Green"], ["#4fd1c5", "Teal"], ["#5aa9ff", "Blue"],
                                    ["#a78bfa", "Violet"], ["#ff6fb5", "Pink"], ["#ff6b6b", "Red"], ["#e8ecf5", "White"]]
    readonly property var tiles: [["small", "Small"], ["normal", "Normal"], ["large", "Large"]]
    readonly property var corners: [["auto", "From the design"], ["round", "Round"], ["soft", "Soft"], ["square", "Square"]]
    readonly property var highlights: [["auto", "From the design"], ["filled", "Filled"], ["outline", "Outlined"], ["glow", "Glowing"]]
    readonly property var letters: [["auto", "From the design"], ["manrope", "Manrope"], ["inter", "Inter"], ["serif", "Book letters"], ["typewriter", "Typewriter"]]
    readonly property var backgrounds: [["design", "From the design"], ["scene", "Scene"], ["color", "Plain colour"], ["blend", "Colour blend"], ["photo", "My photo"], ["potd", "Picture of the day"]]
    function nameOf(list, id) { return (list.find(x => x[0] === id) || list[0])[1] }
    function pick(title, key, list) { App.choose(title, list.map(a => ({text: a[1], v: a[0]})), list.findIndex(a => a[0] === Settings.values[key]), (i, o) => { if (o) Settings.set(key, o.v) }) }
    readonly property string night: Settings.values["look.night_design"] || "same"
    function clock(h) { return App.hour(h) }
    function hour(title, key) { App.pickHour(title, Settings.values[key], h => Settings.set(key, h)) }

    Choices {
        options: Theme.designIds.map(d => ({id: d, name: Theme.designs[d].name, design: d}))
        current: Settings.values["look.design"] || "aurora"
        picture: Component { DesignPreview {} }
        onChosen: id => Settings.set("look.design", id)
    }
    Line {
        icon: "moon"
        title: "At night"
        description: page.night === "same" ? "The same design all day" : "From " + page.clock(Settings.values["look.night_from"]) + " until " + page.clock(Settings.values["look.night_until"])
        value: page.night === "same" ? "Same" : Theme.designs[page.night].name
        onActivated: page.pick("Design at night", "look.night_design", [["same", "The same all day"]].concat(Theme.designIds.map(d => [d, Theme.designs[d].name])))
    }
    Line { visible: page.night !== "same"; icon: "clock"; title: "Night starts"; value: page.clock(Settings.values["look.night_from"]); onActivated: page.hour("Night starts", "look.night_from") }
    Line { visible: page.night !== "same"; icon: "sun-horizon"; title: "Night ends"; value: page.clock(Settings.values["look.night_until"]); onActivated: page.hour("Night ends", "look.night_until") }
    Heading { text: "Home screen" }
    Choices {
        columns: 4
        options: [["featured", "Big banner"], ["apps", "Apps first"], ["wall", "App wall"], ["clock", "Big clock"]].map(l => ({id: l[0], name: l[1], layout: l[0]}))
        current: Settings.values["look.layout"] || "featured"
        picture: Component { DesignPreview {} }
        onChosen: id => Settings.set("look.layout", id)
    }
    Line { icon: "squares-four"; title: "App tiles"; value: page.nameOf(page.tiles, Settings.values["look.tiles"]); onActivated: page.pick("App tiles", "look.tiles", page.tiles) }
    Line { icon: "house-line"; title: "More for the home screen"; description: "Rows, weather, greeting, countdown, note and more"; onActivated: App.stack.push(home); Component { id: home; HomeOptionsPage {} } }
    Heading { text: "Background" }
    Line {
        icon: "image"
        title: "Background"
        value: page.nameOf(page.backgrounds, Settings.values["background.kind"])
        onActivated: App.stack.push(background)
        Component { id: background; BackgroundPage {} }
    }
    Line { icon: "moon-stars"; title: "Screensaver"; onActivated: App.stack.push(saver); Component { id: saver; SaverPage {} } }
    Heading { text: "Details" }
    Line {
        icon: "palette"
        title: "Accent colour"
        value: page.nameOf(page.accents, Settings.values["look.accent"])
        onActivated: App.stack.push(accent)
        Component {
            id: accent
            SettingsPage {
                title: "Accent colour"
                subtitle: "For switches, sliders and progress"
                Choices {
                    columns: 4
                    options: page.accents.map(a => ({id: a[0], name: a[1]}))
                    current: Settings.values["look.accent"] || "auto"
                    picture: Component { Rectangle { property var option: ({}); color: option.id === "auto" ? Theme.d.accent : option.id || "black" } }
                    onChosen: id => Settings.set("look.accent", id)
                }
            }
        }
    }
    Line { icon: "corners-out"; title: "Corners"; value: page.nameOf(page.corners, Settings.values["look.corners"]); onActivated: page.pick("Corners", "look.corners", page.corners) }
    Line { icon: "cursor-click"; title: "Highlight"; description: "How the thing you have selected stands out"; value: page.nameOf(page.highlights, Settings.values["look.highlight"]); onActivated: page.pick("Highlight", "look.highlight", page.highlights) }
    Line { icon: "text-aa"; title: "Lettering"; value: page.nameOf(page.letters, Settings.values["look.letters"]); onActivated: page.pick("Lettering", "look.letters", page.letters) }
    Line {
        icon: "arrow-counter-clockwise"
        kind: "plain"
        title: "Back to the original look"
        onActivated: App.ask("Back to the original look?", "Design, layout, details and background go back to how the TV came.", [{text: "Go back", go: true}, {text: "Cancel"}], (i, o) => {
            if (o && o.go) for (const k of Object.keys(Settings.values)) if (/^(look|background)\./.test(k)) Settings.reset(k)
        })
    }
}
