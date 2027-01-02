import QtQuick
import TV.UI

FocusScope {
    id: root
    property double from: 0
    property double before: 0
    property bool going: false
    property double shown: 0
    property var laps: []
    function text(ms) { const s = Math.floor(ms / 1000), two = n => String(n).padStart(2, "0"); return (s >= 3600 ? Math.floor(s / 3600) + ":" + two(Math.floor(s / 60) % 60) : Math.floor(s / 60)) + ":" + two(s % 60) + "." + Math.floor(ms / 100) % 10 }
    function total() { return before + (going ? Date.now() - from : 0) }
    function toggle() { if (going) { before = total(); going = false } else { from = Date.now(); going = true } shown = total() }
    Timer { interval: 100; repeat: true; running: root.going; onTriggered: root.shown = root.total() }
    TvText { text: "Stopwatch"; kind: "title"; anchors.horizontalCenter: parent.horizontalCenter }
    Column {
        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 180 }
        spacing: 48
        TvText { anchors.horizontalCenter: parent.horizontalCenter; text: root.text(root.shown); font.pixelSize: 190; font.weight: Font.ExtraBold }
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 24
            TvButton { id: go; focus: true; icon: root.going ? "pause" : "play"; text: root.going ? "Stop" : root.before ? "Go on" : "Start"; KeyNavigation.right: lap; onActivated: root.toggle() }
            TvButton { id: lap; icon: "flag"; text: "Lap"; KeyNavigation.right: clear; onActivated: if (root.going) root.laps = [root.total()].concat(root.laps) }
            TvButton { id: clear; icon: "arrow-counter-clockwise"; text: "Reset"; onActivated: { root.going = false; root.before = root.shown = 0; root.laps = [] } }
        }
        Column {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 6
            Repeater {
                model: root.laps.slice(0, 6)
                TvText { required property int index; required property double modelData; text: "Lap " + (root.laps.length - index) + "    " + root.text(modelData - (root.laps[index + 1] || 0)) + "    " + root.text(modelData); muted: index > 0 }
            }
        }
    }
}
