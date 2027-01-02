import QtQuick
import TV.System
import TV.UI

// Hours and minutes: Up and Down change, Left and Right go between them, OK takes them. As a time of day or as a length.
Modal {
    id: root
    property string title
    property bool length: false
    property int hours: 7
    property int minutes: 0
    property int part: 0
    signal accepted(int hours, int minutes)
    function pick(t, h, m, asLength) { title = t; hours = h; minutes = m; length = asLength; part = asLength ? 1 : 0; open(); keys.forceActiveFocus() }
    function turn(by) {
        if (part === 0) hours = (hours + by + 24) % 24
        else minutes = (minutes + by + 60) % 60
    }
    Rectangle {
        anchors.centerIn: parent
        width: 860; height: 560
        radius: Theme.radiusLarge
        color: Theme.bgRaised
        border { width: 1; color: Theme.line }
        TvText { anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 48 } text: root.title; kind: "heading" }
        FocusScope {
            id: keys
            objectName: "time"
            anchors.fill: parent
            focus: true
            Accessible.name: hour.text + ":" + minute.text
            Keys.onUpPressed: root.turn(1)
            Keys.onDownPressed: root.turn(root.part === 1 && root.minutes === 0 && root.length ? 59 : -1)
            Keys.onLeftPressed: root.part = 0
            Keys.onRightPressed: root.part = 1
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return && !event.isAutoRepeat) { event.accepted = true; if (root.length && !root.hours && !root.minutes) return; root.close(); root.accepted(root.hours, root.minutes) }
            }
            Row {
                anchors.centerIn: parent
                spacing: 24
                Wheel { id: hour; lit: root.part === 0; text: root.length || Clock.h24 ? String(root.hours) : String(root.hours % 12 || 12); under: root.length ? "hours" : Clock.h24 ? "" : root.hours < 12 ? "AM" : "PM"; onTurned: by => { root.part = 0; root.turn(by) } }
                Wheel { id: minute; lit: root.part === 1; text: String(root.minutes).padStart(2, "0"); under: root.length ? "minutes" : ""; onTurned: by => { root.part = 1; root.turn(by) } }
            }
            TvText { anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 36 } text: "Up and Down to change, OK when it's right"; kind: "caption"; dim: true }
        }
    }
    component Wheel: Column {
        id: wheel
        property string text
        property string under
        property bool lit
        signal turned(int by)
        spacing: 8
        Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "caret-up"; size: 44; color: wheel.lit ? Theme.accent : Theme.textDim; MouseArea { anchors.fill: parent; onClicked: wheel.turned(1) } }
        Rectangle {
            width: 220; height: 170
            radius: Theme.radius
            color: wheel.lit ? Theme.focusFill : Theme.surface
            border { width: wheel.lit ? Theme.focusBorder : 0; color: Theme.ringColor }
            TvText { anchors.centerIn: parent; text: wheel.text; font.pixelSize: 110; font.weight: Font.Bold; color: wheel.lit ? Theme.focusText : Theme.text }
        }
        Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "caret-down"; size: 44; color: wheel.lit ? Theme.accent : Theme.textDim; MouseArea { anchors.fill: parent; onClicked: wheel.turned(-1) } }
        TvText { anchors.horizontalCenter: parent.horizontalCenter; text: wheel.under || " "; muted: true }
    }
}
