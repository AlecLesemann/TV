import QtQuick
import TV.System
import TV.UI
import "logic.js" as Logic

ListTool {
    id: page
    title: "Sun and moon"
    subtitle: place.length === 3 ? place[0] : ""
    busy: towns.busy
    readonly property var place: Settings.values["weather.place"] || []
    readonly property date today: Clock.now
    readonly property var moon: Logic.moon(today.getTime())
    readonly property var sun: place.length === 3 ? Logic.sun(place[1], place[2], today.getFullYear(), today.getMonth(), today.getDate()) : null
    readonly property var before: place.length === 3 ? Logic.sun(place[1], place[2], today.getFullYear(), today.getMonth(), today.getDate() - 1) : null
    function length(s) { return s && s.rise ? s.set - s.rise : 0 }
    function hours(ms) { const m = Math.round(ms / 60000); return Math.floor(m / 60) + " h " + m % 60 + " min" }
    Towns { id: towns }
    Item {
        width: parent.width; height: 360
        Row {
            x: 28; spacing: 56
            // The lit part: half a disc, and an ellipse that adds to it or takes from it.
            Item {
                width: 300; height: 300
                readonly property bool growing: page.moon.age < 14.765
                rotation: growing ? 0 : 180
                Rectangle { anchors.fill: parent; radius: 150; color: "#2a2f3c" }
                Item { x: 150; width: 150; height: 300; clip: true; Rectangle { x: -150; width: 300; height: 300; radius: 150; color: "#eceadf" } }
                Rectangle { anchors.centerIn: parent; width: 300; height: 300; radius: 150; color: page.moon.lit > 0.5 ? "#eceadf" : "#2a2f3c"; transform: Scale { origin.x: 150; xScale: Math.abs(1 - 2 * page.moon.lit) } }
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8
                TvText { text: page.moon.name; kind: "title" }
                TvText { text: Math.round(page.moon.lit * 100) + "% lit"; muted: true }
                TvText { text: "Full moon around " + Qt.locale("en_US").toString(new Date(page.moon.full), "MMMM d"); muted: true }
                TvText { text: "New moon around " + Qt.locale("en_US").toString(new Date(page.moon.fresh), "MMMM d"); muted: true }
            }
        }
    }
    Line { visible: !page.sun; icon: "map-pin"; title: "Choose your town"; description: "For sunrise and sunset. The weather uses it too."; onActivated: towns.find() }
    Line { visible: !!page.sun && !!page.sun.rise; kind: "info"; icon: "sun-horizon"; title: "Sunrise"; value: page.sun && page.sun.rise ? Clock.format(new Date(page.sun.rise)) : "" }
    Line { visible: !!page.sun && !!page.sun.rise; kind: "info"; icon: "moon-stars"; title: "Sunset"; value: page.sun && page.sun.rise ? Clock.format(new Date(page.sun.set)) : "" }
    Line { visible: !!page.sun && !!page.sun.rise; kind: "info"; icon: "sun"; title: "Daylight"; value: page.hours(page.length(page.sun)); description: { const s = Math.round((page.length(page.sun) - page.length(page.before)) / 1000); return Math.floor(Math.abs(s) / 60) + " min " + Math.abs(s) % 60 + " s " + (s < 0 ? "less" : "more") + " than yesterday" } }
    Line { visible: !!page.sun && !page.sun.rise; kind: "info"; icon: "sun"; title: page.sun && page.sun.up ? "The sun stays up all day" : "The sun doesn't rise today" }
    Line { visible: !!page.sun; icon: "map-pin"; title: "Another town"; onActivated: towns.find() }
}
