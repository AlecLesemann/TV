import QtQuick
import QtQuick.Effects

// The focus treatment of buttons and lines: solid, outlined or glowing, as the design says. Put it under the contents.
Item {
    id: root
    property bool shown: false
    property real radius: Theme.radius
    anchors.fill: parent
    opacity: shown ? 1 : 0
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: Theme.fast } }
    Loader {
        anchors.fill: parent
        active: Theme.highlight === "glow"
        sourceComponent: RectangularShadow { radius: root.radius; blur: 36; spread: 4; color: Theme.alpha(Theme.accent, 0.6) }
    }
    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: Theme.focusFill
        border.width: Theme.focusBorder
        border.color: Theme.ringColor
    }
}
