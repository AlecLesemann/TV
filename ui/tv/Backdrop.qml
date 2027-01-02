import QtQuick

// Full-screen background that follows the content: tinted light, or artwork fading into the page.
Item {
    id: root
    property color tint: Theme.glow
    property string image                 // file: or https: URL; empty for light only
    property real dimming: 0              // 0 to 1, for pages with much text

    property bool artOnly: false          // something else already fills the background
    // Kept in a texture and redrawn only while the tint changes, so scrolling over it costs one copy.
    ShaderEffect {
        anchors.fill: parent
        visible: !root.artOnly
        layer.enabled: true
        property color base: Theme.bg
        // On a light page a deep colour would look like a stain, so it is mixed with white first.
        property color tint: Theme.highContrast ? Theme.bg : Theme.light ? Theme.blend(Theme.mood(root.tint), Qt.color("#ffffff"), 0.5) : Theme.mood(root.tint)
        property real shade: Theme.light ? 0.06 : 0.45
        property color tint2: Qt.hsla((tint.hslHue + 0.92) % 1, tint.hslSaturation, tint.hslLightness * 0.8, 1)
        property real strength: 0.62 * (1 - root.dimming * 0.6)
        property real aspect: width / Math.max(1, height)
        Behavior on tint { ColorAnimation { duration: Theme.slow } }
        fragmentShader: "qrc:/qt/qml/TV/UI/shaders/glow.frag.qsb"
    }

    property bool _first: true
    onImageChanged: {
        const next = _first ? a : b
        const previous = _first ? b : a
        previous.wanted = false
        next.source = image
        next.wanted = image !== ""
        _first = !_first
    }
    component Art: Item {
        id: art
        property alias source: picture.source
        property bool wanted: false
        anchors { right: parent.right; top: parent.top }
        width: parent.width * 0.8
        height: width * 9 / 16
        opacity: wanted && picture.status === Image.Ready ? 1 - root.dimming * 0.75 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }
        Image { id: picture; visible: false; asynchronous: true; sourceSize.width: 1600 }
        ShaderEffect {
            anchors.fill: parent
            property var source: picture
            property size size: Qt.size(width, height)
            property size pictureSize: Qt.size(picture.implicitWidth, picture.implicitHeight)
            fragmentShader: "qrc:/qt/qml/TV/UI/shaders/art.frag.qsb"
        }
    }
    Art { id: a }
    Art { id: b }
}
