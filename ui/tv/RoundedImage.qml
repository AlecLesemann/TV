import QtQuick

// An image cropped to fill with rounded corners. Shows nothing until it has loaded.
Item {
    id: root
    property alias source: image.source
    property real radius: Theme.radius
    property real zoom: 1
    readonly property bool ready: image.status === Image.Ready
    readonly property bool failed: image.status === Image.Error
    Image {
        id: image
        visible: false
        asynchronous: true
        // Decoded at the size shown on this screen, no larger.
        // Both sides are given because an SVG would otherwise keep its own height and look squeezed.
        readonly property real density: Theme.focusScale * Math.max(1, Screen.height * Screen.devicePixelRatio / 1080)
        fillMode: Image.PreserveAspectCrop
        sourceSize: Qt.size(Math.ceil(root.width * density), Math.ceil(root.height * density))
    }
    ShaderEffect {
        anchors.fill: parent
        opacity: root.ready ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        property var source: image
        property size size: Qt.size(width, height)
        property size pictureSize: Qt.size(image.implicitWidth, image.implicitHeight)
        property real radius: root.radius
        property real zoom: root.zoom
        fragmentShader: "qrc:/qt/qml/TV/UI/shaders/rounded.frag.qsb"
    }
}
