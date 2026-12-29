import QtQuick
import QtQuick.Effects

// The card focus treatment: a white outline standing off the edge, and a soft shadow. Put it first in the card.
Item {
    id: root
    property bool shown: false
    property real radius: Theme.radius
    anchors.fill: parent
    opacity: shown ? 1 : 0
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: Theme.fast } }
    RectangularShadow {
        anchors.fill: parent
        radius: root.radius
        blur: 48
        offset.y: 18
        color: "#99000000"
    }
    Rectangle {
        anchors.fill: parent
        anchors.margins: -Theme.ring * 2
        radius: root.radius + Theme.ring * 2
        color: "transparent"
        border.width: Theme.ring
        border.color: Theme.focusFill
        antialiasing: true
    }
}
