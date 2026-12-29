import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    title: "Accessibility"
    subtitle: App.profile ? "For " + App.profile.name + "'s profile" : ""
    readonly property var sizes: [[0.9, "Small"], [1.0, "Standard"], [1.15, "Large"], [1.3, "Larger"], [1.5, "Largest"]]
    Line {
        icon: "text-aa"
        title: "Text size"
        value: (sizes.find(s => Math.abs(s[0] - Theme.textScale) < 0.01) || ["", Math.round(Theme.textScale * 100) + "%"])[1]
        onActivated: App.choose("Text size", sizes.map(s => ({text: s[1], scale: s[0]})), sizes.findIndex(s => Math.abs(s[0] - Theme.textScale) < 0.01), (i, o) => { if (o) Settings.set("accessibility.text_scale", o.scale) })
    }
    Line {
        icon: "circle-half"
        kind: "toggle"
        title: "High contrast"
        description: "Black background, white text and thicker outlines"
        checked: Settings.values["accessibility.high_contrast"] === true
        onToggled: next => Settings.set("accessibility.high_contrast", next)
    }
    Line {
        icon: "person-simple-run"
        kind: "toggle"
        title: "Reduce motion"
        description: "Switches off sliding and zooming"
        checked: Settings.values["accessibility.reduce_motion"] === true
        onToggled: next => Settings.set("accessibility.reduce_motion", next)
    }
    Line { icon: "subtitles"; title: "Subtitles and audio"; onActivated: App.stack.push(subs); Component { id: subs; SubtitlesPage {} } }
}
