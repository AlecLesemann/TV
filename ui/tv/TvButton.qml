import QtQuick

// Pill button. White when focused. Set `primary` for the main action of a screen, `icon` alone for a round button.
Focusable {
    id: root
    property string text
    property string icon
    property bool primary: false
    property bool danger: false
    property bool checked: false
    property bool busy: false
    readonly property color ink: focused ? (danger ? "#b3202a" : Theme.focusText) : danger ? Theme.danger : Theme.text
    implicitHeight: Math.max(72, Theme.body * 2.4)
    implicitWidth: text ? row.implicitWidth + 64 : implicitHeight
    opacity: enabled ? 1 : 0.4
    scale: pressed ? 0.97 : focused ? 1.04 : 1
    Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.easing } }
    Accessible.name: text || icon

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: root.primary || root.checked ? Theme.surfaceStrong : Theme.surface
        border.width: Theme.highContrast ? 2 : 0
        border.color: Theme.line
    }
    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: Theme.focusFill
        opacity: root.focused ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
    }
    Row {
        id: row
        anchors.centerIn: parent
        spacing: 14
        Spinner { visible: root.busy; size: 32; color: root.ink; anchors.verticalCenter: parent.verticalCenter }
        Icon {
            visible: root.icon !== "" && !root.busy
            name: root.icon
            size: 34
            filled: root.checked || root.focused
            color: root.ink
            anchors.verticalCenter: parent.verticalCenter
        }
        TvText {
            visible: root.text !== ""
            text: root.text
            color: root.ink
            anchors.verticalCenter: parent.verticalCenter
        }
    }
}
