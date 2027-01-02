import QtQuick
import org.kde.layershell as LayerShell
import TV.UI

// Volume and short messages, above everything and never taking the focus.
Item {
    id: root
    property bool suppressVolume: false
    property var queue: []
    property var current: null
    property bool volumeShown: false

    function toast(message, icon, ms) {
        if (current && current.message === message) { timer.restart(); return }
        queue = queue.concat([{message: message, icon: icon, ms: Math.max(1500, ms || 4000)}]).slice(-4)
        if (!current) _next()
    }
    function _next() {
        if (!queue.length) { current = null; return }
        current = queue[0]
        queue = queue.slice(1)
        timer.interval = current.ms
        timer.restart()
    }
    function showVolume() { if (!suppressVolume) { volumeShown = true; volumeTimer.restart() } }
    Timer { id: timer; onTriggered: root._next() }
    Timer { id: volumeTimer; interval: 1800; onTriggered: root.volumeShown = false }

    Loader {
        active: root.current !== null || root.volumeShown
        sourceComponent: Window {
            id: window
            readonly property real fit: Math.max(0.5, Screen.height / 1080)
            visible: true
            title: "TV notice"
            color: "transparent"
            width: Math.round(860 * fit)
            height: Math.round(260 * fit)
            flags: Qt.WindowTransparentForInput | Qt.FramelessWindowHint
            LayerShell.Window.scope: "tvos-overlay"
            LayerShell.Window.layer: LayerShell.Window.LayerOverlay
            LayerShell.Window.anchors: LayerShell.Window.AnchorTop | LayerShell.Window.AnchorRight
            LayerShell.Window.exclusionZone: -1
            LayerShell.Window.keyboardInteractivity: LayerShell.Window.KeyboardInteractivityNone
            Column {
                width: 860
                scale: window.fit
                transformOrigin: Item.TopLeft
                topPadding: Theme.marginY
                spacing: 16
                Rectangle {
                    visible: root.volumeShown
                    x: 860 - Theme.marginX - width
                    width: 460
                    height: 80
                    radius: Theme.pill(80)
                    color: Theme.bgRaised
                    border.width: 1
                    border.color: Theme.line
                    Icon { x: 26; anchors.verticalCenter: parent.verticalCenter; size: 36; filled: true; name: Tv.muted || Tv.volume === 0 ? "speaker-slash" : Tv.volume < 50 ? "speaker-low" : "speaker-high" }
                    ProgressLine {
                        x: 84
                        width: 270
                        anchors.verticalCenter: parent.verticalCenter
                        value: Tv.muted ? 0 : Tv.volume / 100
                        fill: Theme.text
                    }
                    TvText { anchors { right: parent.right; rightMargin: 28; verticalCenter: parent.verticalCenter } text: Tv.muted ? "Off" : Tv.volume }
                }
                Rectangle {
                    visible: root.current !== null
                    x: 860 - Theme.marginX - width
                    width: Math.min(740, words.implicitWidth + 130)
                    height: Math.max(80, words.implicitHeight + 36)
                    radius: Theme.radiusLarge
                    color: Theme.bgRaised
                    border.width: 1
                    border.color: Theme.line
                    Icon { x: 28; anchors.verticalCenter: parent.verticalCenter; size: 36; filled: true; name: root.current ? root.current.icon : ""; color: Theme.accent }
                    TvText {
                        id: words
                        x: 88
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, 610)
                        text: root.current ? root.current.message : ""
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                    }
                }
            }
        }
    }
}
