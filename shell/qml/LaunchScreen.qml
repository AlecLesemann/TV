import QtQuick
import TV.UI

// Shown from pressing OK until the app's window arrives, so that a slow start never looks like nothing happened.
FocusScope {
    id: root
    readonly property var app: Tv.launching ? Tv.app(Tv.launching) || {name: ""} : last
    property var last: ({name: ""})
    readonly property bool shown: Tv.launching !== ""
    property Item returnTo: null
    anchors.fill: parent
    z: 1150
    opacity: shown ? 1 : 0
    visible: opacity > 0
    enabled: shown
    Behavior on opacity { NumberAnimation { duration: Theme.normal } }
    onShownChanged: {
        if (shown) { last = app; returnTo = Window.activeFocusItem; forceActiveFocus() }
        else { focus = false; if (returnTo) returnTo.forceActiveFocus(); returnTo = null }
    }
    Keys.onPressed: event => {
        event.accepted = true
        if (event.key === Qt.Key_Back && !event.isAutoRepeat) { Tv.closeApp(Tv.launching); Tv.launching = "" }
    }
    Timer {
        interval: 25000
        running: root.shown
        onTriggered: { const n = root.app.name; Tv.launching = ""; Tv.launchFailed(n, "It took too long to start. Check the network and try again.") }
    }
    Rectangle { anchors.fill: parent; anchors.margins: -400; color: Theme.bg }
    Backdrop { anchors.fill: parent; anchors.margins: -200; tint: root.app.color || Theme.colorFor(root.app.name || "") }
    Column {
        anchors.centerIn: parent
        spacing: 48
        AppTile {
            width: 480
            showName: false
            enabled: false
            app: Object.assign({}, root.app, {state: "", installed: true})
            anchors.horizontalCenter: parent.horizontalCenter
            scale: root.shown ? 1 : 0.9
            Behavior on scale { NumberAnimation { duration: Theme.slow; easing.type: Theme.easing } }
        }
        Spinner { anchors.horizontalCenter: parent.horizontalCenter; color: Theme.textMuted }
    }
}
