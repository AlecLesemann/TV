import QtQuick
import TV.System

// Root of every TV application: full screen, laid out in a logical space 1080 high (1920 wide on a 16:9 screen) and
// scaled to the real one. Children go in that space. Honours the overscan setting.
Window {
    id: root
    default property alias content: stage.data
    property alias stage: stage
    readonly property real fit: Math.min(width / 1920, height / 1080) || 1
    readonly property real inset: 1 - (Number(Settings.values["display.overscan_percent"]) || 0) / 50
    width: 1920
    height: 1080
    visible: true
    visibility: Application.arguments.indexOf("--windowed") > 0 ? Window.Windowed : Window.FullScreen
    color: Theme.bg

    FocusScope {
        id: stage
        width: Math.round(root.width / root.fit)
        height: Math.round(root.height / root.fit)
        anchors.centerIn: parent
        scale: root.fit * root.inset
        focus: true
        // The pointer disappears as soon as the remote is used.
        Keys.onPressed: event => { Pointer.active = false; event.accepted = false }
        HoverHandler {
            cursorShape: Pointer.active ? Qt.ArrowCursor : Qt.BlankCursor
        }
    }
    Timer { interval: 4000; running: Pointer.active; onTriggered: Pointer.active = false }
}
