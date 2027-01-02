import QtQuick
import TV.System
import TV.UI

// A line under the top bar with what the viewer asked for: greeting, note, countdown and a second clock. Empty by default.
Item {
    id: root
    readonly property string greeting: Settings.values["home.greeting"] !== true ? "" : (Clock.hour < 5 ? "Good night" : Clock.hour < 12 ? "Good morning" : Clock.hour < 18 ? "Good afternoon" : "Good evening")
                                       + (Tv.profile && Tv.profile.name ? ", " + Tv.profile.name : "")
    readonly property string note: Settings.values["home.note"] || ""
    readonly property var event: Settings.values["home.countdown"] || []           // [name, "yyyy-mm-dd", every year]
    readonly property string countdown: {
        if (event.length < 2) return ""
        const p = String(event[1]).split("-").map(Number), t = Clock.now, today = new Date(t.getFullYear(), t.getMonth(), t.getDate())
        let day = new Date(p[0], p[1] - 1, p[2])
        if (event[2]) { day = new Date(t.getFullYear(), p[1] - 1, p[2]); if (day < today) day = new Date(t.getFullYear() + 1, p[1] - 1, p[2]) }
        const n = Math.round((day - today) / 86400000)
        return n < 0 ? "" : n === 0 ? event[0] + " is today!" : n === 1 ? event[0] + " is tomorrow" : n + " days until " + event[0]
    }
    readonly property string zone: Settings.values["home.second_clock"] || ""
    readonly property var parts: [["hand-waving", greeting], ["note", note], ["confetti", countdown],
        ["globe", zone ? zone.split("/").pop().replace(/_/g, " ") + " " + TimeZones.format(Clock.now, zone, Clock.h24 ? "HH:mm" : "h:mm AP") : ""]].filter(p => p[1])
    height: parts.length ? 96 : 0
    visible: parts.length > 0
    Row {
        x: Theme.marginX
        y: 30
        spacing: 56
        Repeater {
            model: root.parts
            Row {
                required property var modelData
                spacing: 14
                Icon { name: modelData[0]; size: 32; color: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
                TvText { text: modelData[1]; muted: true; width: Math.min(implicitWidth, 760) }
            }
        }
    }
}
