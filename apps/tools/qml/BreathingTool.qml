import QtQuick
import TV.UI

FocusScope {
    id: root
    readonly property var ways: [["Calm", [4, 0, 6, 0], "In for 4 seconds, out for 6"], ["Box", [4, 4, 4, 4], "In, hold, out, hold: 4 seconds each"], ["4-7-8", [4, 7, 8, 0], "In for 4, hold for 7, out for 8"]]
    property int way: 0
    property bool going: false
    property int step: 0
    property int left_: 0
    property int breaths: 0
    readonly property var times: ways[way][1]
    function next(from) {
        let s = from
        while (times[s % 4] === 0) s++
        if (s >= 4) { breaths++; s %= 4 }
        step = s; left_ = times[s]
        if (s === 0 || s === 2) { grow.stop(); grow.to = s === 0 ? 1 : 0.45; grow.duration = left_ * 1000; grow.start() }
    }
    function toggle() { if (going) { going = false; grow.stop() } else { breaths = 0; going = true; ball.scale = 0.45; next(0) } }
    Timer { interval: 1000; repeat: true; running: root.going; onTriggered: if (root.left_ > 1) root.left_--; else root.next(root.step + 1) }
    TvText { text: "Breathing"; kind: "title"; anchors.horizontalCenter: parent.horizontalCenter }
    TvText { y: 76; text: root.going ? root.breaths + (root.breaths === 1 ? " breath" : " breaths") : root.ways[root.way][2]; muted: true; anchors.horizontalCenter: parent.horizontalCenter }
    Item {
        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 150 }
        width: 600; height: 600
        Rectangle { anchors.fill: parent; radius: 300; color: "transparent"; border { width: 3; color: Theme.line } }
        Rectangle { id: ball; anchors.fill: parent; radius: 300; scale: 0.45; color: Theme.accent; opacity: 0.85; NumberAnimation on scale { id: grow; running: false; easing.type: Easing.InOutSine } }
        TvText { anchors.centerIn: parent; text: root.going ? ["Breathe in", "Hold", "Breathe out", "Hold"][root.step] : "Ready?"; kind: "title"; color: Theme.accentText }
        TvText { anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter; verticalCenterOffset: 66 } visible: root.going; text: root.left_; kind: "heading"; color: Theme.accentText }
    }
    Row {
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 40 }
        spacing: 24
        TvButton { id: go; focus: true; icon: root.going ? "stop" : "play"; text: root.going ? "Stop" : "Start"; KeyNavigation.right: kinds.itemAt(0); onActivated: root.toggle() }
        Repeater {
            id: kinds
            model: root.ways.length
            TvButton { required property int index; text: root.ways[index][0]; checked: root.way === index; onActivated: { root.going = false; grow.stop(); ball.scale = 0.45; root.way = index }
                       Keys.onLeftPressed: (kinds.itemAt(index - 1) || go).forceActiveFocus(); Keys.onRightPressed: if (kinds.itemAt(index + 1)) kinds.itemAt(index + 1).forceActiveFocus() }
        }
    }
}
