import QtQuick
import TV.UI

// Full-screen pictures that show a screen's faults. Left and Right go through them.
FocusScope {
    id: root
    readonly property var tests: [["#ffffff", "White: look for dark or coloured spots"], ["#000000", "Black: look for light from the edges and bright dots"], ["#ff0000", "Red"], ["#00ff00", "Green"], ["#0000ff", "Blue"],
        ["steps", "Every step should look different from the next"], ["grid", "The lines should be straight, and the outer one visible all around"], ["bars", "Colours"], ["text", "Small letters should be sharp"]]
    property int at: 0
    readonly property string kind: tests[at][0]
    focus: true
    Accessible.name: tests[at][1]
    Keys.onLeftPressed: { at = (at + tests.length - 1) % tests.length; hint.show() }
    Keys.onRightPressed: { at = (at + 1) % tests.length; hint.show() }
    Keys.onPressed: event => { if (event.key === Qt.Key_Return) { event.accepted = true; at = (at + 1) % tests.length; hint.show() } }
    Component.onCompleted: hint.show()
    Item {
        // The page has margins; the picture doesn't.
        x: -Theme.marginX; y: -Theme.marginY
        width: root.Window.width; height: root.Window.height
        Rectangle { anchors.fill: parent; color: root.kind[0] === "#" ? root.kind : "#000000" }
        Column {
            anchors.fill: parent; visible: root.kind === "steps"
            Repeater { model: 2; Row { required property int index; Repeater { model: 20; Rectangle { required property int index; readonly property real v: parent.index ? index / 60 : 1 - index / 60; width: root.Window.width / 20; height: root.Window.height / 2; color: Qt.rgba(v, v, v, 1); TvText { anchors.centerIn: parent; text: parent.index + 1; kind: "caption"; color: parent.v > 0.5 ? "#555555" : "#888888" } } } } }
        }
        Item {
            anchors.fill: parent; visible: root.kind === "grid"
            Repeater { model: 17; Rectangle { required property int index; x: Math.min(index * parent.width / 16, parent.width - 2); width: 2; height: parent.height; color: "#ffffff" } }
            Repeater { model: 10; Rectangle { required property int index; y: Math.min(index * parent.height / 9, parent.height - 2); height: 2; width: parent.width; color: "#ffffff" } }
            Rectangle { anchors.centerIn: parent; width: parent.height * 0.9; height: width; radius: width / 2; color: "transparent"; border { width: 2; color: "#ffffff" } }
        }
        Row { anchors.fill: parent; visible: root.kind === "bars"; Repeater { model: ["#bfbfbf", "#bfbf00", "#00bfbf", "#00bf00", "#bf00bf", "#bf0000", "#0000bf"]; Rectangle { required property string modelData; width: root.Window.width / 7; height: root.Window.height; color: modelData } } }
        Column { anchors.centerIn: parent; visible: root.kind === "text"; spacing: 18; Repeater { model: [14, 18, 22, 28, 36, 48]; TvText { required property int modelData; text: modelData + "  The quick brown fox jumps over the lazy dog. 0123456789"; font.pixelSize: modelData; color: "#ffffff" } } }
        Rectangle {
            id: hint
            function show() { opacity = 1; fade.restart() }
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 70 }
            width: words.implicitWidth + 64; height: 76; radius: 38
            color: "#cc202430"
            TvText { id: words; anchors.centerIn: parent; text: root.tests[root.at][1] + "   ‹ ›"; color: "#ffffff" }
            Timer { id: fade; interval: 3500; onTriggered: hint.opacity = 0 }
            Behavior on opacity { NumberAnimation { duration: 400 } }
        }
    }
}
