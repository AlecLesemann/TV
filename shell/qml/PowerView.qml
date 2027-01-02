import QtQuick
import TV.UI

FocusScope {
    id: root
    signal done()
    component Choice: Focusable {
        id: choice
        property string text
        property string icon
        width: 220
        height: 250
        Accessible.name: text
        Rectangle {
            id: disc
            width: 152; height: 152; radius: Theme.pill(152)
            border.width: choice.focused ? Theme.focusBorder : 0
            border.color: Theme.ringColor
            anchors.horizontalCenter: parent.horizontalCenter
            color: choice.focused ? Theme.focusFill : Theme.surfaceStrong
            scale: choice.focused ? 1.1 : 1
            Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.easing } }
            Behavior on color { ColorAnimation { duration: Theme.fast } }
            Icon { anchors.centerIn: parent; name: choice.icon; size: 64; color: choice.focused ? Theme.focusText : Theme.text }
        }
        TvText { anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter } text: choice.text; muted: !choice.focused }
    }
    Row {
        anchors.centerIn: parent
        spacing: 48
        Choice { id: sleep; focus: true; text: "Sleep"; icon: "moon"; KeyNavigation.right: off; onActivated: { root.done(); Tv.sleep() } }
        Choice { id: off; text: "Turn off"; icon: "power"; KeyNavigation.right: again; onActivated: { root.done(); Tv.powerOff() } }
        Choice { id: again; text: "Restart"; icon: "arrow-clockwise"; KeyNavigation.right: cancel; onActivated: { root.done(); Tv.restart() } }
        Choice { id: cancel; text: "Cancel"; icon: "x"; onActivated: root.done() }
    }
}
