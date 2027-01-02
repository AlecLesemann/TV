import QtQuick
import TV.UI
import TV.Spotify

// What is playing. Down opens what comes next. The layout follows the music screen of apps/player.
FocusScope {
    id: root
    required property var app
    readonly property var item: Player.item || ({})
    property bool dimmed: false            // after a while, to protect the screen
    property bool saved: false
    property bool queueOpen: false
    Component.onCompleted: { app.nowShown = true; Player.send("get_queue"); look() }
    Component.onDestruction: app.nowShown = false
    Connections { target: Player; function onItemChanged() { root.look() } }
    property string _looked
    function look() {
        const uri = item.uri || ""
        if (uri === _looked) return
        _looked = uri; saved = false
        if (uri) Spot.isSaved(uri, (on, e) => { if (root && !e && _looked === uri) saved = on })
    }
    Timer { id: rest; interval: 180000; running: root.visible && Player.playing && !root.dimmed; onTriggered: root.dimmed = true }
    function wake() { rest.restart(); if (dimmed) { dimmed = false; return true } return false }

    Keys.priority: Keys.BeforeItem
    Keys.onPressed: event => {
        if (wake()) { event.accepted = true; return }
        if (event.key === Qt.Key_Back && queueOpen) { event.accepted = true; queueOpen = false; play.forceActiveFocus(); return }
        event.accepted = false
    }

    Backdrop { anchors.fill: parent; tint: Theme.colorFor(root.item.album && root.item.album.name || root.item.title || "") }
    Row {
        x: Theme.marginX; y: Theme.marginY
        spacing: 16
        opacity: root.dimmed ? 0 : 1
        Icon { name: "spotify-logo"; size: 48; filled: true; color: Theme.text; anchors.verticalCenter: parent.verticalCenter }
        TvText { anchors.verticalCenter: parent.verticalCenter; kind: "heading"; text: "Spotify" }
        TvText { anchors.verticalCenter: parent.verticalCenter; muted: true; text: Player.context && Player.context.title ? "Playing from " + Player.context.title : "" }
    }
    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.queueOpen ? 130 : (parent.height - height) / 2
        Behavior on y { NumberAnimation { duration: Theme.normal; easing.type: Theme.easing } }
        spacing: 96
        opacity: root.dimmed ? 0 : 1
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }
        Rectangle {
            width: root.queueOpen ? 380 : 560; height: width
            Behavior on width { NumberAnimation { duration: Theme.normal; easing.type: Theme.easing } }
            radius: 8
            color: Theme.surface
            Icon { anchors.centerIn: parent; name: "music-notes"; size: 200; filled: true; color: Theme.textDim }
            RoundedImage { anchors.fill: parent; radius: 8; source: root.item.large || root.item.image || "" }
        }
        Column {
            width: 900
            anchors.verticalCenter: parent.verticalCenter
            spacing: 14
            TvText { width: parent.width; kind: "title"; text: root.item.title || "Nothing is playing"; wrapMode: Text.WordWrap; maximumLineCount: root.queueOpen ? 1 : 3 }
            TvText { width: parent.width; kind: "heading"; muted: true; text: [root.item.explicit ? "Explicit" : "", root.item.subtitle].filter(Boolean).join(" · "); visible: text !== "" }
            TvText { width: parent.width; dim: true; text: root.item.album ? root.item.album.name : ""; visible: text !== "" }
            Item { width: 1; height: 20 }
            ProgressLine { width: parent.width; value: root.item.duration ? Player.position / root.item.duration : 0 }
            Item {
                width: parent.width; height: 40
                TvText { kind: "caption"; muted: true; text: Spot.clock(Player.position) }
                TvText { kind: "caption"; dim: true; text: Player.quality; anchors.horizontalCenter: parent.horizontalCenter }
                TvText { kind: "caption"; muted: true; text: Spot.clock(root.item.duration || 0); anchors.right: parent.right }
            }
            Row {
                id: buttons
                spacing: 20
                readonly property var all: [shuffle, back, play, forward, repeat, heart]
                function step(d) { const i = all.findIndex(b => b.activeFocus) + d; if (i >= 0 && i < all.length) all[i].forceActiveFocus() }
                Keys.onLeftPressed: step(-1)
                Keys.onRightPressed: step(1)
                Keys.onDownPressed: if (Player.upcoming.length) { root.queueOpen = true; row.forceActiveFocus() }
                TvButton { id: shuffle; icon: "shuffle"; checked: Player.shuffle; Accessible.name: "Shuffle"; onActivated: Player.setShuffle(!Player.shuffle) }
                TvButton { id: back; icon: "skip-back"; Accessible.name: "Previous"; onActivated: Player.previous() }
                TvButton { id: play; focus: true; icon: Player.playing ? "pause" : "play"; primary: true; Accessible.name: Player.playing ? "Pause" : "Play"; onActivated: Player.toggle() }
                TvButton { id: forward; icon: "skip-forward"; Accessible.name: "Next"; onActivated: Player.next() }
                TvButton { id: repeat; icon: Player.repeat === "track" ? "repeat-once" : "repeat"; checked: Player.repeat !== "off"; Accessible.name: "Repeat"; onActivated: Player.setRepeat(({off: "context", context: "track", track: "off"})[Player.repeat]) }
                TvButton { id: heart; icon: "heart"; checked: root.saved; enabled: !!root.item.uri; Accessible.name: root.saved ? "Remove from your library" : "Save to your library"
                    onActivated: { const on = !root.saved, uri = root.item.uri; Spot.save(uri, on, e => { if (root && !e && root.item.uri === uri) root.saved = on }) } }
            }
            TvText { kind: "caption"; dim: true; visible: !root.queueOpen && Player.upcoming.length > 0; text: "Next: " + (Player.upcoming.length ? Player.upcoming[0].title : "") + ".  Press Down for the queue." }
        }
    }
    ContentRow {
        id: row
        y: 560
        width: parent.width
        visible: root.queueOpen
        opacity: root.dimmed ? 0 : 1
        title: "Next up"
        // The same song can be in the queue twice.
        items: Player.upcoming.map((t, i) => Object.assign({}, t, {id: i + t.uri}))
        itemHeight: 240 + 20 + Theme.caption * 2.6
        Keys.onUpPressed: { root.queueOpen = false; play.forceActiveFocus() }
        onCountChanged: if (!count && root.queueOpen) { root.queueOpen = false; play.forceActiveFocus() }
        delegate: SpotCard {
            required property int index
            required property var modelData
            implicitWidth: 240
            item: modelData
            hasMenu: false
            // There is no command to jump, so skip as often as needed.
            onActivated: { for (let i = 0; i <= index; i++) Player.next(); root.queueOpen = false; play.forceActiveFocus() }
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
            TvText { muted: true; text: root.item.subtitle || "" }
        }
        Timer { interval: 30000; repeat: true; running: root.dimmed; onTriggered: small.spot++ }
        MouseArea { anchors.fill: parent; enabled: root.dimmed; onClicked: root.wake() }
    }
}
