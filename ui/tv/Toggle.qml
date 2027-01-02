import QtQuick

// The switch drawing only. Rows and buttons around it take the focus.
Rectangle {
    id: root
    property bool on: false
    property bool onLight: false       // drawn on a focused (white) row
    width: 76
    height: 44
    radius: Theme.pill(44)
    color: on ? Theme.accent : onLight ? Theme.focusTrack : Theme.surfaceStrong
    border.width: Theme.highContrast ? 2 : 0
    border.color: onLight ? "#000000" : "#ffffff"
    Rectangle {
        width: 34; height: 34; radius: Theme.pill(34)
        y: 5
        x: 5 + slide * 32
        property real slide: root.on ? 1 : 0
        Behavior on slide { NumberAnimation { duration: Theme.fast; easing.type: Theme.easing } }
        color: "#ffffff"
    }
}
