import QtQuick
import TV.System
import TV.UI

// The weather now and for the next days.
FocusScope {
    id: root
    signal done()
    function clock(t) { const p = t.split(":"); return Clock.format(new Date(2000, 0, 1, p[0], p[1])) }
    Keys.onPressed: event => { if (event.key === Qt.Key_Return) { event.accepted = true; root.done() } }
    Accessible.name: "Weather, " + Weather.text
    Rectangle {
        anchors.centerIn: parent
        width: 1500
        height: content.height + 112
        radius: Theme.radiusLarge
        color: Theme.bgRaised
        border.width: 1
        border.color: Theme.line
        MouseArea { anchors.fill: parent }
        Column {
            id: content
            x: 64; y: 56
            width: parent.width - 128
            spacing: 44
            Row {
                spacing: 32
                Icon { name: Weather.icon; size: 130; filled: true; color: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
                TvText { text: Weather.now; kind: "display"; anchors.verticalCenter: parent.verticalCenter }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    TvText { text: Weather.place[0] || ""; kind: "heading" }
                    TvText { text: Weather.words + (Weather.sun ? "   Sunrise " + root.clock(Weather.sun.rise) + ", sunset " + root.clock(Weather.sun.set) : ""); muted: true }
                }
            }
            Row {
                spacing: 20
                Repeater {
                    model: Weather.days
                    Rectangle {
                        required property var modelData
                        width: (content.width - 5 * 20) / 6
                        height: day.height + 48
                        radius: Theme.radius
                        color: Theme.surface
                        Column {
                            id: day
                            y: 24
                            width: parent.width
                            spacing: 12
                            TvText { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: modelData.day; kind: "caption"; font.weight: Font.Bold }
                            Icon { anchors.horizontalCenter: parent.horizontalCenter; name: modelData.icon; size: 72 }
                            TvText { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: modelData.high; kind: "heading" }
                            TvText { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: modelData.low; muted: true }
                            TvText { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: modelData.rain === undefined || modelData.rain === null ? "" : modelData.rain + "% rain"; kind: "caption"; dim: true }
                        }
                    }
                }
            }
            TvText { text: "From Open-Meteo.com"; kind: "caption"; dim: true }
        }
    }
}
