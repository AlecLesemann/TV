import QtQuick
import TV.System
import TV.UI

FocusScope {
    id: root
    required property var player
    required property var app
    required property var media
    readonly property var item: app.item || ({})
    property bool dimmed: false            // after a while, to protect the screen
    readonly property string artwork: item.poster || ""
    Timer { id: rest; interval: 180000; running: root.visible && root.app.active; onTriggered: root.dimmed = true }
    function wake() { rest.restart(); if (dimmed) { dimmed = false; return true } return false }
    onVisibleChanged: dimmed = false

    Keys.priority: Keys.BeforeItem
    Keys.onPressed: event => {
        if (wake()) { event.accepted = true; return }
        const again = event.isAutoRepeat
        event.accepted = true
        switch (event.key) {
        case Qt.Key_Back: if (!again) app.leave(); break
        case Qt.Key_MediaTogglePlayPause: case Qt.Key_MediaPlay: case Qt.Key_MediaPause: if (!again) player.paused = !player.paused; break
        case Qt.Key_MediaStop: app.leave(); break
        case Qt.Key_MediaNext: if (!again) app.next(); break
        case Qt.Key_MediaPrevious: if (!again) app.previous(); break
        case Qt.Key_AudioForward: player.seek(Math.min(player.duration - 1, player.position + 10)); break
        case Qt.Key_AudioRewind: player.seek(player.position - 10); break
        default: event.accepted = false
        }
    }
    function time(s) { s = Math.max(0, Math.floor(s)); return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0") }

    Backdrop { anchors.fill: parent; tint: Theme.colorFor(root.item.album || root.item.title || "") }
    Row {
        id: page
        anchors.centerIn: parent
        spacing: 96
        opacity: root.dimmed ? 0 : 1
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }
        Rectangle {
            width: 560; height: 560
            radius: Theme.radiusLarge
            color: Theme.surface
            Icon { anchors.centerIn: parent; name: "music-notes"; size: 200; filled: true; color: Theme.textDim }
            RoundedImage { anchors.fill: parent; radius: Theme.radiusLarge; source: root.artwork }
        }
        Column {
            width: 900
            anchors.verticalCenter: parent.verticalCenter
            spacing: 14
            TvText { width: parent.width; kind: "title"; text: root.item.title || ""; wrapMode: Text.WordWrap; maximumLineCount: 3 }
            TvText { width: parent.width; kind: "heading"; muted: true; text: root.item.artist || ""; visible: text !== "" }
            TvText { width: parent.width; dim: true; text: root.item.album || ""; visible: text !== "" }
            Item { width: 1; height: 24 }
            ProgressLine { width: parent.width; value: root.player.duration > 0 ? root.player.position / root.player.duration : 0 }
            Item {
                width: parent.width; height: 40
                TvText { kind: "caption"; muted: true; text: root.time(root.player.position) }
                TvText { kind: "caption"; muted: true; text: root.time(root.player.duration); anchors.right: parent.right }
            }
            Item { width: 1; height: 8 }
            Row {
                id: buttons
                spacing: 20
                readonly property var all: [shuffle, back, play, forward, repeat]
                function step(d) { const i = all.findIndex(b => b.activeFocus) + d; if (i >= 0 && i < all.length) all[i].forceActiveFocus() }
                Keys.onLeftPressed: step(-1)
                Keys.onRightPressed: step(1)
                TvButton {
                    id: shuffle; icon: "shuffle"; checked: root.app.shuffle; Accessible.name: "Shuffle"
                    onActivated: {
                        root.app.shuffle = !root.app.shuffle
                        const id = root.item.id
                        if (root.app.shuffle) { root.app.queue = [id].concat(root.app.shuffled(root.app.queue.filter(x => x !== id))); root.app.index = 0 }
                        else { root.app.queue = root.app.playback.queue; root.app.index = Math.max(0, root.app.queue.indexOf(id)) }
                    }
                }
                TvButton { id: back; icon: "skip-back"; Accessible.name: "Previous"; onActivated: root.app.previous() }
                TvButton { id: play; focus: true; icon: root.player.paused ? "play" : "pause"; primary: true; Accessible.name: root.player.paused ? "Play" : "Pause"; onActivated: root.player.paused = !root.player.paused }
                TvButton { id: forward; icon: "skip-forward"; Accessible.name: "Next"; onActivated: root.app.next() }
                TvButton { id: repeat; icon: "repeat"; checked: root.app.repeat; Accessible.name: "Repeat"; onActivated: root.app.repeat = !root.app.repeat }
            }
            TvText { kind: "caption"; dim: true; visible: root.app.queue.length > 1; text: (root.app.index + 1) + " of " + root.app.queue.length }
        }
    }
    // Resting: only the title, moving slowly.
    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: root.dimmed ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 1500 } }
        Column {
            id: small
            property int spot: 0
            x: 160 + (spot * 379) % 900
            y: 140 + (spot * 233) % 640
            opacity: 0.55
            TvText { kind: "heading"; text: root.item.title || "" }
            TvText { muted: true; text: root.item.artist || "" }
        }
        Timer { interval: 30000; repeat: true; running: root.dimmed; onTriggered: small.spot++ }
        MouseArea { anchors.fill: parent; enabled: root.dimmed; onClicked: root.wake() }
    }
}
