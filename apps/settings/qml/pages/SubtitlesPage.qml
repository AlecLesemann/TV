import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Subtitles and audio"
    subtitle: "For your own films, Plex and Jellyfin. Streaming apps have their own settings."
    readonly property var languages: [["", "As in the film"], ["en", "English"], ["fr", "French"], ["es", "Spanish"], ["de", "German"], ["it", "Italian"], ["pt", "Portuguese"], ["nl", "Dutch"], ["pl", "Polish"],
        ["uk", "Ukrainian"], ["ru", "Russian"], ["tr", "Turkish"], ["ar", "Arabic"], ["hi", "Hindi"], ["pa", "Punjabi"], ["zh", "Chinese"], ["ja", "Japanese"], ["ko", "Korean"], ["vi", "Vietnamese"], ["tl", "Tagalog"]]
    function name(code) { return (languages.find(l => l[0] === code) || ["", code])[1] }
    function pick(title, key) { App.choose(title, languages.map(l => ({text: l[1], code: l[0]})), languages.findIndex(l => l[0] === Settings.values[key]), (i, o) => { if (o) Settings.set(key, o.code) }) }
    Line { icon: "subtitles"; kind: "toggle"; title: "Show subtitles"; checked: Settings.values["subtitles.enabled"] === true; onToggled: next => Settings.set("subtitles.enabled", next) }
    Line { icon: "translate"; title: "Subtitle language"; value: page.name(Settings.values["subtitles.language"]); onActivated: page.pick("Subtitle language", "subtitles.language") }
    Line { icon: "text-aa"; kind: "slider"; title: "Subtitle size"; from: 50; to: 200; step: 10; number: Settings.values["subtitles.size"] || 100; onMoved: next => Settings.set("subtitles.size", next) }
    Rectangle {
        width: parent.width
        height: 130
        radius: Theme.radius
        color: "#000000"
        clip: true
        TvText { anchors.centerIn: parent; text: "This is how subtitles look."; color: "#ffffff"; font.pixelSize: 40 * (Settings.values["subtitles.size"] || 100) / 100 }
    }
    Line { icon: "chat-circle-text"; title: "Spoken language"; value: page.name(Settings.values["audio.language"]); onActivated: page.pick("Spoken language", "audio.language") }
}
