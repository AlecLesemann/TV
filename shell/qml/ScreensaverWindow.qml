import QtQuick
import org.kde.layershell as LayerShell
import TV.System
import TV.UI

// Clock, photos or drifting light, over everything while Power1 says the TV is idle. Any button ends it.
Item {
    id: root
    property bool _on: false
    readonly property bool showing: _on
    function start() { if (Settings.values["screensaver.enabled"] !== false) _on = true }
    function dismiss() { _on = false }

    Weather { id: weather; active: root._on }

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
                Backdrop {
                    anchors.fill: parent
                    anchors.margins: -300
                    visible: window.style === "art"
                    tint: ["#24407a", "#5a2f6e", "#1f5a5e", "#7a4524", "#2d3f8f", "#6e2f45"][window.tick % 6]
                }
                Image {
                    anchors.fill: parent
                    visible: window.style === "photos"
                    asynchronous: true
                    fillMode: Image.PreserveAspectFit
                    sourceSize: Qt.size(3840, 2160)
                    source: visible ? (p => p.backdrop || p.poster || "")(Tv.photos[window.tick % Tv.photos.length]) : ""
                    opacity: status === Image.Ready ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 1200 } }
                }
                // Moves to a new place every 20 seconds, so that nothing burns in.
                Column {
                    id: face
                    readonly property bool small: window.style === "photos"
                    readonly property var spots: [[0.12, 0.2], [0.55, 0.6], [0.2, 0.62], [0.58, 0.18], [0.34, 0.4]]
                    x: small ? Theme.marginX : parent.width * spots[window.tick % 5][0]
                    y: small ? parent.height - height - Theme.marginY : parent.height * spots[window.tick % 5][1]
                    // Nothing is drawn between the fades, so the GPU rests.
                    property bool lit: false
                    Component.onCompleted: lit = true
                    Timer { id: fade; interval: 18000; running: true; onTriggered: face.lit = false }
                    Connections { target: window; function onTickChanged() { face.lit = true; fade.restart() } }
                    opacity: lit ? 0.85 : 0
                    Behavior on opacity { NumberAnimation { duration: 1500 } }
                    TvText { text: Clock.time; font.pixelSize: face.small ? 72 : 190; font.weight: Font.Bold; font.letterSpacing: face.small ? -2 : -8 }
                    TvText { text: Clock.date; kind: "heading"; muted: true; font.weight: Font.Medium }
                    Item { width: 1; height: 14; visible: outside.visible }
                    Row {
                        id: outside
                        visible: weather.text !== ""
                        spacing: 16
                        Icon { name: weather.icon; size: 44; color: Theme.textMuted; anchors.verticalCenter: parent.verticalCenter }
                        TvText { text: weather.text; kind: "heading"; muted: true; font.weight: Font.Medium; anchors.verticalCenter: parent.verticalCenter }
                    }
                }
            }
        }
    }
}
