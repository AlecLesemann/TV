import QtQuick
import "focus.js" as Focus

// Base for anything shown over the current screen. Place it as a direct child of the TvWindow or the page.
// Takes the focus when opened, keeps it inside, and gives it back when closed. Back closes it.
FocusScope {
    id: root
    property bool opened: false
    property bool dismissable: true
    property color scrim: Theme.scrim
    property var _returnTo: []
    default property alias content: holder.data
    signal closed()
    signal dismissed()                   // closed with Back
    anchors.fill: parent
    z: 1000
    visible: holder.opacity > 0 || opened
    enabled: opened

    function open() {
        if (opened)
            return
        _returnTo = Focus.remember(Window.window ? Window.window.activeFocusItem : null)
        opened = true
        forceActiveFocus()
    }
    function close() {
        if (!opened)
            return
        const back = _returnTo
        _returnTo = []
        opened = false
        focus = false
        Focus.restore(back)
        closed()
    }
    Keys.onPressed: event => {
        event.accepted = true
        if (event.key === Qt.Key_Back && !event.isAutoRepeat && dismissable) {
            close()
            dismissed()
        }
    }
    Rectangle {
        anchors.fill: parent
        anchors.margins: -400            // covers the overscan border too
        color: root.scrim
        opacity: holder.opacity
        MouseArea { anchors.fill: parent; hoverEnabled: true; onClicked: if (root.dismissable) { root.close(); root.dismissed() } }
    }
    Item {
        id: holder
        anchors.fill: parent
        opacity: root.opened ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.normal; easing.type: Theme.easing } }
    }
}
