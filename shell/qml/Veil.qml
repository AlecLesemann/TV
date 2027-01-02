import QtQuick
import org.kde.layershell as LayerShell
import TV.System
import TV.UI

// Night light and dimmer: one see-through layer over everything, which no button or pointer ever reaches.
// A window cannot multiply what lies under it, so warmth is a thin deep orange, which takes more from blue than from red.
Item {
    id: root
    readonly property bool warm: Settings.values["comfort.night_light"] === true && Theme.within(Clock.hour, Settings.values["comfort.night_from"], Settings.values["comfort.night_until"])
    readonly property real warmth: warm ? 0.0035 * (Number(Settings.values["comfort.night_strength"]) || 50) : 0      // at most 0.35
    readonly property real dim: Math.min(0.8, (Number(Settings.values["comfort.dim"]) || 0) / 100)
    readonly property real cover: 1 - (1 - warmth) * (1 - dim)
    Loader {
        active: root.cover > 0
        sourceComponent: Window {
            visible: true
            title: "TV veil"
            width: Screen.width
            height: Screen.height
            color: "transparent"
            flags: Qt.WindowTransparentForInput | Qt.FramelessWindowHint
            LayerShell.Window.scope: "tvos-veil"
            LayerShell.Window.layer: LayerShell.Window.LayerOverlay
            LayerShell.Window.anchors: LayerShell.Window.AnchorTop | LayerShell.Window.AnchorBottom | LayerShell.Window.AnchorLeft | LayerShell.Window.AnchorRight
            LayerShell.Window.exclusionZone: -1
            LayerShell.Window.keyboardInteractivity: LayerShell.Window.KeyboardInteractivityNone
            Rectangle {
                readonly property real part: root.warmth * (1 - root.dim) / Math.max(0.001, root.cover)
                anchors.fill: parent
                color: Qt.rgba(0.62 * part, 0.24 * part, 0, root.cover)
                Behavior on color { ColorAnimation { duration: 800 } }
            }
        }
    }
}
