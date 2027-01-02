import QtQuick
import TV.System
import TV.UI

// Shown once after an update, and from Settings > About.
FocusScope {
    id: root
    signal done()
    readonly property var news: [
        ["palette", "Seven designs", "Aurora, Midnight, Daylight, Cinema, Neon, Retro and Forest, four home screens, and your own colours."],
        ["image", "Backgrounds and screensavers", "Moving scenes, blends, your photos or the picture of the day. Seventeen screensavers."],
        ["youtube-logo", "YouTube, like YouTube", "A new look, comments and likes."],
        ["toolbox", "Tools", "Timers, alarms, lists, calculator, currencies, radio, news, sleep sounds and more in one app."],
        ["house-line", "More on the home screen", "Weather, a note, a countdown, a second clock, and “Surprise me”."],
        ["device-mobile", "More from your phone", "Open apps, play YouTube links, send a photo, add to your lists."],
        ["hourglass", "For children", "TV time per day and a bedtime for each child's profile."],
        ["moon-stars", "Easier evenings", "Night light, dimmer, quiet hours, and picture off with the sound on."]
    ]
    Keys.onPressed: event => { if (event.key === Qt.Key_Return) { event.accepted = true; root.done() } }
    Rectangle {
        anchors.centerIn: parent
        width: 1560
        height: content.height + 104
        radius: Theme.radiusLarge
        color: Theme.bgRaised
        border.width: 1
        border.color: Theme.line
        MouseArea { anchors.fill: parent }
        Column {
            id: content
            x: 64; y: 52
            width: parent.width - 128
            spacing: 36
            Column {
                TvText { text: "What’s new"; kind: "title" }
                TvText { text: "Everything is in Settings, or in the new Tools app."; muted: true }
            }
            Grid {
                columns: 2
                columnSpacing: 48
                rowSpacing: 28
                Repeater {
                    model: root.news
                    Row {
                        required property var modelData
                        width: (content.width - 48) / 2
                        spacing: 24
                        Icon { name: modelData[0]; size: 52; color: Theme.accent }
                        Column {
                            width: parent.width - 76
                            spacing: 4
                            TvText { text: modelData[1]; font.weight: Font.Bold; width: parent.width }
                            TvText { text: modelData[2]; kind: "caption"; muted: true; wrapMode: Text.Wrap; maximumLineCount: 3; width: parent.width }
                        }
                    }
                }
            }
            TvButton { text: "OK"; focus: true; onActivated: root.done() }
        }
    }
}
