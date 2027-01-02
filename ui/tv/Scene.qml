import QtQuick
import TV.System

// A drawn landscape. Still by default and then drawn only once; `moving` animates it at `rate` pictures a second.
// It is drawn at `detail` of its size and enlarged, because many TVs run without a graphics chip that could keep up.
ShaderEffect {
    id: root
    readonly property var names: ["mountains", "dunes", "ocean", "stars", "lights", "city", "hills", "waves", "snow", "fire", "flight"]
    property string scene: "mountains"
    property bool moving: false
    property int rate: 12
    property real detail: moving ? 0.5 : 1
    // Uniforms
    property real hour: 21
    property real time: 0
    property real seed: 0
    readonly property real aspect: width / Math.max(1, height)
    fragmentShader: "qrc:/qt/qml/TV/UI/shaders/scene-" + (names.indexOf(scene) >= 0 ? scene : "mountains") + ".frag.qsb"
    layer.enabled: true
    layer.smooth: true
    layer.textureSize: detail < 1 ? Qt.size(Math.ceil(width * detail), Math.ceil(height * detail)) : Qt.size(0, 0)
    // Nothing shows through a scene; without blending the enlarging costs far less.
    layer.effect: ShaderEffect { property var source; blending: false }
    property double _began: 0
    Timer {
        running: root.moving && root.visible && !Theme.reduceMotion
        repeat: true
        interval: 1000 / root.rate
        triggeredOnStart: true
        onTriggered: {
            const now = Date.now()
            if (!root._began) root._began = now
            root.time = (now - root._began) / 1000 % 3600      // small numbers keep the shader exact
        }
    }
}
