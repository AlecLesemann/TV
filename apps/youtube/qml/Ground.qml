import QtQuick
import TV.UI

// What is behind a page: plain and dark, or light in the colour of what is chosen.
Item {
    id: root
    property color tint: "#7a2430"
    property real dimming: 0.35
    Rectangle { anchors.fill: parent; visible: Look.tv; color: Look.bg }
    Loader { anchors.fill: parent; active: !Look.tv; sourceComponent: Backdrop { tint: root.tint; dimming: root.dimming } }
}
