import QtQuick
import org.kde.layershell as LayerShell
import TV.System
import TV.UI

// Rings for the alarms, timers and reminders of the Tools app, over whatever is on.
Item {
    id: root
    property var ring: null
    property int count: 0
    signal ringing()
    readonly property var nextUp: Rings.all.filter(r => r.on !== false).sort((a, b) => a.at - b.at)[0] || null
    onNextUpChanged: Qt.callLater(look)
    function look() {
        if (ring || !nextUp || !Settings.loaded) return
        const late = Date.now() - nextUp.at
        if (late < 0) return
        // An alarm nobody heard because the TV was off is no use later.
        if (nextUp.kind === "alarm" && late > 10 * 60000) { Rings.settle(nextUp); return }
        ring = nextUp
        root.ringing()
        sound.ring(ring.kind === "reminder" ? 2 : 120)
        giveUp.restart()
    }
    function finish(again) {
        const r = ring
        sound.stop()
        giveUp.stop()
        if (!r) return
        Rings.settle(r, again)
        ring = null
        Qt.callLater(look)
    }
    SoundPlayer { id: sound }
    Timer { id: giveUp; interval: 180000; onTriggered: if (root.ring && root.ring.kind !== "reminder") root.finish(0); else sound.stop() }
    Timer { interval: 500; repeat: true; running: root.nextUp !== null && root.ring === null; onTriggered: root.look() }

    Loader {
        active: root.ring !== null
        sourceComponent: TvWindow {
            title: "Ringing"
            color: "transparent"
            LayerShell.Window.scope: "tvos-ring"
            LayerShell.Window.layer: LayerShell.Window.LayerOverlay
            LayerShell.Window.anchors: LayerShell.Window.AnchorTop | LayerShell.Window.AnchorBottom | LayerShell.Window.AnchorLeft | LayerShell.Window.AnchorRight
            LayerShell.Window.exclusionZone: -1
            LayerShell.Window.keyboardInteractivity: LayerShell.Window.KeyboardInteractivityExclusive
            Rectangle { anchors { fill: parent; margins: -400 } color: Theme.scrim }
            FocusScope {
                anchors.fill: parent
                focus: true
                Keys.onPressed: event => { event.accepted = true; if (event.key === Qt.Key_Back && !event.isAutoRepeat) root.finish(0) }
                Rectangle {
                    anchors.centerIn: parent
                    width: Math.max(900, buttons.width + 160); height: body.height + 120
                    radius: Theme.radiusLarge
                    color: Theme.bgRaised
                    border { width: 1; color: Theme.line }
                    Column {
                        id: body
                        y: 60
                        width: parent.width
                        spacing: 24
                        Icon {
                            id: bell
                            anchors.horizontalCenter: parent.horizontalCenter; name: root.ring ? ({alarm: "alarm", timer: "timer", reminder: "bell-ringing"})[root.ring.kind] : ""; size: 120; filled: true; color: Theme.accent
                            SequentialAnimation on rotation { running: !Theme.reduceMotion; loops: 40; NumberAnimation { to: 12; duration: 90 } NumberAnimation { to: -12; duration: 180 } NumberAnimation { to: 0; duration: 90 } PauseAnimation { duration: 1100 } }
                        }
                        TvText { anchors.horizontalCenter: parent.horizontalCenter; text: !root.ring ? "" : root.ring.kind === "alarm" ? Clock.time : root.ring.kind === "timer" ? "Time’s up" : root.ring.name; kind: "title"; width: Math.min(implicitWidth, parent.width - 120) }
                        TvText { anchors.horizontalCenter: parent.horizontalCenter; visible: text !== ""; text: !root.ring || root.ring.kind === "reminder" ? "" : root.ring.name === "Alarm" ? "" : root.ring.name; muted: true }
                        Row {
                            id: buttons
                            anchors.horizontalCenter: parent.horizontalCenter
                            spacing: 24
                            TvButton { id: stop; focus: true; icon: "check"; text: root.ring && root.ring.kind === "reminder" ? "Done" : "Stop"; KeyNavigation.right: later; onActivated: root.finish(0) }
                            TvButton { id: later; icon: "clock-clockwise"; text: !root.ring ? "" : root.ring.kind === "alarm" ? "9 more minutes" : root.ring.kind === "timer" ? "One more minute" : "In 10 minutes"; onActivated: root.finish(root.ring.kind === "alarm" ? 9 : root.ring.kind === "timer" ? 1 : 10) }
                        }
                    }
                }
            }
        }
    }
}
