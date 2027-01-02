pragma Singleton
import QtQuick

// Current time, formatted the way the viewer chose. Ticks on the minute.
QtObject {
    id: root
    property date now: new Date()
    readonly property bool h24: Settings.values["system.clock_24h"] === true
    readonly property string zone: Settings.values["system.timezone"] || ""
    onZoneChanged: if (zone) { TimeZones.use(zone); Date.timeZoneUpdated(); now = new Date() }
    readonly property int hour: Number(TimeZones.format(now, zone, "H"))
    readonly property int minute: Number(TimeZones.format(now, zone, "m"))
    readonly property string time: TimeZones.format(now, zone, h24 ? "HH:mm" : "h:mm AP")
    readonly property string date: TimeZones.format(now, zone, "dddd, MMMM d")

    function format(d) { return TimeZones.format(d, zone, h24 ? "HH:mm" : "h:mm AP") }
    // "1 h 24 min" from milliseconds
    function duration(ms) {
        const m = Math.max(1, Math.round(ms / 60000))
        return m < 60 ? m + " min" : Math.floor(m / 60) + " h" + (m % 60 ? " " + (m % 60) + " min" : "")
    }

    property Timer timer: Timer {
        running: true
        repeat: true
        triggeredOnStart: true
        interval: 1000
        onTriggered: {
            root.now = new Date()
            interval = 60050 - (root.now.getTime() % 60000)
        }
    }
}
