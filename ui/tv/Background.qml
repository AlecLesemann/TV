import QtQuick
import TV.System

// The viewer's background: a scene, a colour, a blend, a photo or the picture of the day. It follows the settings unless
// told otherwise. Nothing is drawn for kind "design"; the page's own Backdrop shows then.
Item {
    id: root
    property string kind: Settings.values["background.kind"] || "design"
    property string scene: daily ? scenes[Math.floor(Clock.now.getTime() / 86400000) % scenes.length][0] : Settings.values["background.scene"] || "mountains"
    property string color: Settings.values["background.color"] || "#101a33"
    property string blend: Settings.values["background.blend"] || "dusk"
    property string photo: Settings.values["background.photo"] || ""
    property string when: Settings.values["background.time"] || "auto"
    property real brightness: (Number(Settings.values["background.brightness"]) || 60) / 100
    property real dimming: 0              // 0 to 1, for pages with much text
    readonly property bool daily: Settings.values["background.daily"] === true
    readonly property var scenes: [["mountains", "Mountains"], ["dunes", "Dunes"], ["ocean", "Ocean"], ["stars", "Night sky"],
                                   ["lights", "Northern lights"], ["city", "City"], ["hills", "Hills"], ["waves", "Waves"]]
    readonly property var blends: ({
        dusk: ["Dusk", "#1b1f4b", "#7b3f7f", "#e0785a"], sea: ["Sea", "#062a4a", "#0f6c87", "#4cc2a9"], berry: ["Berry", "#2a0a3a", "#8c1f66", "#e2557a"],
        meadow: ["Meadow", "#0e3528", "#3b8753", "#cfd86a"], ember: ["Ember", "#1a0a0a", "#7a1f16", "#e58a2b"], frost: ["Frost", "#1c2a44", "#5d86b8", "#c9dcef"],
        plum: ["Plum", "#0d0f2b", "#3b2a7a", "#8a6be0"], stone: ["Stone", "#15181d", "#3a424d", "#7c8896"]})
    readonly property var colors: [["Navy", "#101a33"], ["Ink", "#0a0d14"], ["Black", "#000000"], ["Slate", "#2a3340"], ["Teal", "#0c3b40"], ["Green", "#14381f"],
                                   ["Wine", "#3d0f22"], ["Plum", "#2c1645"], ["Brown", "#33200f"], ["Rust", "#5a2413"], ["Sand", "#8a7350"], ["Sky", "#3f6c94"]]
    readonly property real hour: when === "auto" ? Clock.hour + Math.floor(Clock.now.getMinutes() / 10) / 6
                               : ({sunrise: 6.7, day: 12, sunset: 18.6, night: 23})[when] || 12
    clip: true

    Loader {
        anchors.fill: parent
        active: root.kind === "scene"
        sourceComponent: Scene { scene: root.scene; hour: root.hour }
    }
    Rectangle { anchors.fill: parent; visible: root.kind === "color"; color: visible ? root.color : "black" }
    Loader {
        anchors.fill: parent
        active: root.kind === "blend"
        sourceComponent: ShaderEffect {
            readonly property var parts: root.blends[root.blend] || root.blends.dusk
            property color from: parts[1]
            property color middle: parts[2]
            property color to: parts[3]
            layer.enabled: true
            fragmentShader: "qrc:/qt/qml/TV/UI/shaders/blend.frag.qsb"
        }
    }
    Loader { id: day; active: root.kind === "potd"; sourceComponent: PictureOfDay { active: true } }
    Rectangle { anchors.fill: parent; visible: picture.visible && !picture.ready; color: Theme.bgRaised }
    Image {
        id: picture
        readonly property bool ready: status === Image.Ready
        anchors.fill: parent
        visible: root.kind === "photo" || root.kind === "potd"
        asynchronous: true
        fillMode: Image.PreserveAspectCrop
        sourceSize.width: Math.ceil(Math.min(3840, width * Math.max(1, Screen.height * Screen.devicePixelRatio / 1080)))
        source: root.kind === "photo" ? (root.photo ? (root.photo.indexOf(":") > 0 ? "" : "file://") + root.photo : "") : day.item ? day.item.picture : ""
        opacity: ready ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }
    }
    Rectangle { anchors.fill: parent; color: Theme.bg; opacity: 1 - root.brightness * (1 - 0.6 * root.dimming) }
}
