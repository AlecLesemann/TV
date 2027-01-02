import QtQuick
import TV.UI

// The home screen in miniature, in the colours of one design and the shape of one layout.
Rectangle {
    id: root
    property var option: ({})
    property string design: option.design || Theme.design
    property string layout: option.layout || "featured"
    readonly property var d: Theme.designs[design] || Theme.aurora
    readonly property real u: width / 192
    readonly property real corner: (d.corners === "round" ? 2 : d.corners === "soft" ? 1 : 0) * u
    readonly property var tints: ["#c8302a", "#d18b2c", "#2f9e58", "#5a4bc0", "#2b7f98", "#4a5266"]
    clip: true
    gradient: Gradient {
        orientation: Gradient.Horizontal
        GradientStop { position: 0.2; color: root.d.bg }
        GradientStop { position: 1; color: Qt.tint(root.d.bg, Theme.alpha(Qt.color(root.d.glow), 0.7)) }
    }
    component Block: Rectangle { radius: root.corner }
    component Tile: Block {
        property int n: 0
        property bool here: false
        color: root.tints[n % 6]
        Rectangle {
            visible: parent.here
            anchors { fill: parent; margins: -2 * root.u }
            radius: root.corner * 2
            color: "transparent"
            border.width: 1.2 * root.u
            border.color: root.d.highlight === "glow" ? root.d.accent : root.d.focusFill
        }
    }
    Row { x: 10 * root.u; y: 7 * root.u; spacing: 4 * root.u; Repeater { model: 3; Block { width: 12 * root.u; height: 3.5 * root.u; color: index ? root.d.surface : root.d.surfaceStrong } } }
    Block { x: 166 * root.u; y: 7 * root.u; width: 16 * root.u; height: 3.5 * root.u; color: root.d.text }
    // Featured
    Item {
        visible: root.layout === "featured"
        Block { x: 10 * root.u; y: 24 * root.u; width: 62 * root.u; height: 9 * root.u; color: root.d.text }
        Block { x: 10 * root.u; y: 37 * root.u; width: 40 * root.u; height: 3.5 * root.u; color: root.d.textDim }
        Rectangle { x: 10 * root.u; y: 46 * root.u; width: 26 * root.u; height: 9 * root.u; radius: root.d.corners === "round" ? height / 2 : root.corner
                    color: root.d.highlight === "glow" ? root.d.bgRaised : root.d.focusFill; border.width: root.d.highlight === "glow" ? root.u : 0; border.color: root.d.accent }
        Row { x: 10 * root.u; y: 68 * root.u; spacing: 5 * root.u; Repeater { model: 5; Tile { n: index; width: 32 * root.u; height: 18 * root.u } } }
        Block { x: 12 * root.u; y: 82 * root.u; width: 18 * root.u; height: 1.6 * root.u; color: root.d.accent }
    }
    Item {
        visible: root.layout === "apps"
        Row { x: 10 * root.u; y: 22 * root.u; spacing: 6 * root.u; Repeater { model: 6; Tile { n: index; here: index === 0; width: 30 * root.u; height: 17 * root.u } } }
        Row { x: 10 * root.u; y: 52 * root.u; spacing: 6 * root.u; Repeater { model: 4; Tile { n: index + 2; width: 42 * root.u; height: 24 * root.u } } }
        Row { x: 10 * root.u; y: 88 * root.u; spacing: 6 * root.u; Repeater { model: 4; Tile { n: index + 1; width: 42 * root.u; height: 24 * root.u } } }
    }
    Grid {
        visible: root.layout === "wall"
        x: 10 * root.u; y: 22 * root.u; columns: 4; spacing: 6 * root.u
        Repeater { model: 12; Tile { n: index * 5; here: index === 0; width: 38 * root.u; height: 21 * root.u } }
    }
    Item {
        visible: root.layout === "clock"
        TvText { x: 9 * root.u; y: 15 * root.u; text: "20:45"; font.pixelSize: 34 * root.u; font.weight: Font.Bold; color: root.d.text }
        Block { x: 11 * root.u; y: 58 * root.u; width: 48 * root.u; height: 4 * root.u; color: root.d.textDim }
        Row { x: 10 * root.u; y: 76 * root.u; spacing: 6 * root.u; Repeater { model: 6; Tile { n: index; here: index === 0; width: 30 * root.u; height: 17 * root.u } } }
    }
}
