import QtQuick
import org.kde.layershell as LayerShell
import TV.System
import TV.UI

// Clock, photos or drifting light, over everything while Power1 says the TV is idle. Any button ends it.
Item {
    id: root
    property bool _on: false
    property bool _blank: false            // the picture is off while the sound plays on
    readonly property bool showing: _on
    function preview() { _on = true }            // from Settings, also when the screensaver is off
    function start() { if (_blank) return; if (Settings.values["screensaver.enabled"] !== false) _on = true }
    function blank() { _blank = _on = true }
    function dismiss() { _on = _blank = false }

    Loader {
        active: root._on
        sourceComponent: TvWindow {
            id: window
            title: "Screensaver"
            color: "#000000"
            LayerShell.Window.scope: "tvos-screensaver"
            LayerShell.Window.layer: LayerShell.Window.LayerOverlay
            LayerShell.Window.anchors: LayerShell.Window.AnchorTop | LayerShell.Window.AnchorBottom | LayerShell.Window.AnchorLeft | LayerShell.Window.AnchorRight
            LayerShell.Window.exclusionZone: -1
            LayerShell.Window.keyboardInteractivity: LayerShell.Window.KeyboardInteractivityExclusive
            readonly property string wanted: Settings.values["screensaver.style"] || "clock"
            readonly property string style: wanted === "photos" && Tv.photos.length === 0 ? "clock" : wanted
            property int tick: 0
            Timer { interval: 20000; running: true; repeat: true; onTriggered: window.tick++ }
            Item {
                anchors.fill: parent
                focus: true
                Keys.onPressed: event => { event.accepted = true; root.dismiss() }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.BlankCursor
                    onPositionChanged: mouse => { if (Pointer.moved(mapToGlobal(mouse.x, mouse.y))) root.dismiss() }
                    onClicked: root.dismiss()
                }
                Saver {
                    id: saver
                    visible: !root._blank
                    anchors.fill: parent
                    anchors.margins: window.inset < 1 ? -60 : 0
                    style: window.style
                    photos: Tv.photos
                    tick: window.tick
                }
                // Keeps the small clock readable over snow and water.
                Rectangle {
                    visible: face.visible && face.small
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: window.inset < 1 ? -60 : 0 }
                    height: 340
                    gradient: Gradient { GradientStop { position: 0; color: "transparent" } GradientStop { position: 1; color: "#a6000000" } }
                }
                // Moves to a new place every 20 seconds, so that nothing burns in.
                Column {
                    id: face
                    readonly property bool small: !saver.plain && window.style !== "art"
                    readonly property bool atRight: saver.now !== "potd" && Math.floor(window.tick / 9) % 2 === 1      // the other corner every three minutes
                    visible: !root._blank && (saver.plain || window.style === "art" || !saver.ownClock && Settings.values["screensaver.clock"] !== false)
                    readonly property var spots: [[0.12, 0.2], [0.55, 0.6], [0.2, 0.62], [0.58, 0.18], [0.34, 0.4]]
                    x: small ? (atRight ? parent.width - width - Theme.marginX : Theme.marginX) : parent.width * spots[window.tick % 5][0]
                    y: small ? parent.height - height - Theme.marginY : parent.height * spots[window.tick % 5][1]
                    // Nothing is drawn between the fades, so the GPU rests.
                    property bool lit: false
                    Component.onCompleted: lit = true
                    Timer { id: fade; interval: 18000; running: true; onTriggered: if (!face.small || (window.tick + 1) % 9 === 0) face.lit = false }
                    Connections { target: window; function onTickChanged() { face.lit = true; fade.restart() } }
                    opacity: lit ? 0.85 : 0
                    Behavior on opacity { NumberAnimation { duration: 1500 } }
                    TvText { text: Clock.time; color: saver.ink; font.pixelSize: face.small ? 72 : 190; font.weight: Font.Bold; font.letterSpacing: face.small ? -2 : -8 }
                    TvText { text: Clock.date; kind: "heading"; color: saver.soft; font.weight: Font.Medium }
                    Item { width: 1; height: 14; visible: outside.visible }
                    Row {
                        id: outside
                        visible: Weather.text !== ""
                        spacing: 16
                        Icon { name: Weather.icon; size: 44; color: saver.soft; anchors.verticalCenter: parent.verticalCenter }
                        TvText { text: Weather.text; kind: "heading"; color: saver.soft; font.weight: Font.Medium; anchors.verticalCenter: parent.verticalCenter }
                    }
                }
                Rectangle { anchors.fill: parent; anchors.margins: -60; color: "#000000"; visible: Settings.values["screensaver.dim_at_night"] === true && Theme.within(Clock.hour, 21, 7); opacity: 0.6 }
            }
        }
    }
}
