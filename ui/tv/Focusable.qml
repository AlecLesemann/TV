import QtQuick

// Base of everything that can be selected. Handles OK, Menu, and the mouse in the same way everywhere:
// hovering moves focus, so there is never a second highlight.
FocusScope {
    id: root
    signal activated()
    signal menuRequested()
    property bool hasMenu: false
    readonly property bool focused: activeFocus && enabled
    property bool pressed: false
    property var intercept: null          // function(event): return true to take a key before anything else
    activeFocusOnTab: enabled
    Accessible.focusable: true
    Accessible.focused: focused
    Accessible.role: Accessible.Button
    Accessible.onPressAction: activated()

    Keys.onPressed: event => {
        if (root.intercept && root.intercept(event)) {
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Space) {
            event.accepted = true
            if (!event.isAutoRepeat) {
                pressAnimation.restart()
                root.activated()
            }
        } else if (event.key === Qt.Key_Menu && root.hasMenu) {
            event.accepted = true
            root.menuRequested()
        }
    }
    Timer { id: pressAnimation; interval: 110; onRunningChanged: root.pressed = running }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onPositionChanged: mouse => {
            if (Pointer.moved(mapToGlobal(mouse.x, mouse.y)) && !root.activeFocus)
                root.forceActiveFocus(Qt.MouseFocusReason)
        }
        onClicked: mouse => {
            root.forceActiveFocus(Qt.MouseFocusReason)
            if (mouse.button === Qt.RightButton) {
                if (root.hasMenu) root.menuRequested()
            } else {
                pressAnimation.restart()
                root.activated()
            }
        }
        onPressAndHold: if (root.hasMenu) root.menuRequested()
    }
}
