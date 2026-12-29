import QtQuick

Rectangle {
    id: root
    property real value: 0      // 0 to 1
    property color fill: Theme.accent
    implicitHeight: 8
    radius: height / 2
    color: "#59ffffff"
    Rectangle {
        height: parent.height
        radius: parent.radius
        color: root.fill
        width: Math.max(height, parent.width * Math.min(1, Math.max(0, root.value)))
    }
}
