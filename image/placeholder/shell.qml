// Bring-up shell, used only while shell/ has nothing to install.
import QtQuick
import QtQuick.Window
Window {
    visible: true; visibility: Window.FullScreen; color: "#05070d"; title: "tvos-shell"
    Component.onCompleted: console.warn("placeholder ready")
    Row {
        id: row; anchors.centerIn: parent; spacing: 24; focus: true
        property int current: 0
        Keys.onRightPressed: current = Math.min(4, current + 1)
        Keys.onLeftPressed: current = Math.max(0, current - 1)
        Keys.onReturnPressed: console.warn("ok " + current)
        onCurrentChanged: console.warn("focus " + current)
        Repeater { model: 5
            Rectangle { required property int index
                width: 200; height: 120; radius: 16; color: row.current === index ? "#e8ecff" : "#1b2136"
                scale: row.current === index ? 1.12 : 1; Behavior on scale { NumberAnimation { duration: 140 } }
                Text { anchors.centerIn: parent; text: "Tile " + (parent.index + 1); font.pixelSize: 32; color: row.current === parent.index ? "#05070d" : "white" } } }
    }
}
