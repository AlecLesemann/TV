import QtQuick

// Artwork tile with a caption underneath. Use shape "wide" (16:9), "poster" (2:3) or "square".
Focusable {
    id: root
    property string title
    property string subtitle
    property string image
    property string icon: "film-strip"     // shown when there is no artwork
    property color tint: Theme.colorFor(title)
    property real progress: 0
    property string shape: "wide"
    property string badge
    property bool showCaption: true
    property real corner: Theme.radius    // of the artwork
    implicitWidth: shape === "wide" ? 384 : shape === "poster" ? 220 : 260
    readonly property real artHeight: shape === "wide" ? width * 9 / 16 : shape === "poster" ? width * 1.5 : width
    implicitHeight: artHeight + (showCaption ? caption.height + 20 : 0)
    z: focused ? 1 : 0
    Accessible.name: title + (subtitle ? ", " + subtitle : "")

    Item {
        id: art
        width: parent.width
        height: root.artHeight
        scale: root.pressed ? 1.02 : root.focused ? Theme.focusScale : 1
        Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.easing } }

        FocusRing { shown: root.focused; radius: root.corner }
        Rectangle {
            anchors.fill: parent
            radius: root.corner
            visible: !picture.ready
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.lighter(root.tint, 1.15) }
                GradientStop { position: 1; color: Qt.darker(root.tint, 1.9) }
            }
            Icon {
                anchors.centerIn: parent
                name: root.icon
                size: Math.min(parent.width, parent.height) * 0.34
                filled: true
                color: "#d9ffffff"
            }
        }
        RoundedImage { id: picture; anchors.fill: parent; radius: root.corner; source: root.image }
        Rectangle {
            visible: root.badge !== ""
            anchors { right: parent.right; top: parent.top; margins: 12 }
            width: badgeText.implicitWidth + 24
            height: badgeText.implicitHeight + 8
            radius: 10
            color: "#cc0a0d14"
            TvText { id: badgeText; kind: "caption"; text: root.badge; color: "#f3f5fa"; anchors.centerIn: parent }
        }
        ProgressLine {
            visible: root.progress > 0
            value: root.progress
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 16 }
        }
    }
    Column {
        id: caption
        visible: root.showCaption
        y: root.artHeight + 20
        width: parent.width
        spacing: 2
        TvText {
            width: parent.width
            text: root.title
            kind: "caption"
            font.weight: Font.Bold
            color: root.focused ? Theme.text : Theme.textMuted
        }
        TvText { width: parent.width; text: root.subtitle; kind: "caption"; dim: true; visible: text !== "" }
    }
}
