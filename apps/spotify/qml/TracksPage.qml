import QtQuick
import TV.UI
import TV.Spotify

// An album, playlist, podcast, or Liked Songs: picture and buttons on the left, what is in it on the right.
FocusScope {
    id: root
    required property var app
    required property var item
    property var tracks: []
    property int total: -1
    property int next: 0
    property bool loading: false
    property string problem
    property bool saved: false
    property bool savable: false

    function load() {
        if (loading || total >= 0 && next >= total) return
        loading = true
        Spot.tracks(item, next, (v, e, n, at) => {
            if (!root) return
            loading = false
            if (e) {
                if (total < 0) total = 0
                problem = item.kind === "playlist" && (e.status === 403 || e.status === 404) ? "Spotify does not let other apps list what is in this playlist, but Play works." : e.message
                return
            }
            tracks = tracks.concat(v)
            total = at > next ? n : Math.min(n, at)   // an empty page is the end, whatever the total says
            next = at
        })
    }
    function play(index, shuffled) {
        if (item.uri && index < 0) Player.play(item.uri, shuffled)
        else if (shuffled) { Player.setShuffle(true); Player.playIn(tracks, Math.floor(Math.random() * Math.min(tracks.length, 50)), "") }
        else Player.playIn(tracks, Math.max(0, index), item.kind === "album" || item.kind === "playlist" ? item.uri : "")
        app.showNow()
    }
    Component.onCompleted: {
        load()
        if (item.uri) Spot.isSaved(item.uri, (on, e) => { if (root && !e) { saved = on; savable = true } })
    }

    Backdrop { anchors.fill: parent; tint: Theme.colorFor(root.item.title); dimming: 0.25 }
    Column {
        x: Theme.marginX
        anchors.verticalCenter: parent.verticalCenter
        width: 480
        spacing: 18
        Rectangle {
            width: 480; height: 480; radius: 8; color: Theme.surface
            Icon { anchors.centerIn: parent; name: root.item.kind === "liked" ? "heart" : "music-notes"; size: 180; filled: true; color: Theme.textDim }
            RoundedImage { anchors.fill: parent; radius: 8; source: root.item.large || root.item.image || "" }
        }
        TvText { width: parent.width; kind: "heading"; text: root.item.title; wrapMode: Text.WordWrap; maximumLineCount: 2 }
        TvText { width: parent.width; muted: true; text: [root.item.subtitle, root.item.year, root.total > 0 ? root.total + (root.item.kind === "show" ? " episodes" : root.total === 1 ? " song" : " songs") : ""].filter(Boolean).join(" · ") }
        Row {
            id: buttons
            spacing: 16
            readonly property var all: [playButton, shuffleButton, heart].filter(b => b.visible && b.enabled)
            function step(d) { const i = all.findIndex(b => b.activeFocus) + d; if (i >= 0 && i < all.length) { all[i].forceActiveFocus(); return true } return false }
            Keys.onLeftPressed: event => { event.accepted = step(-1) }
            Keys.onRightPressed: if (!step(1) && root.tracks.length) list.forceActiveFocus()
            Keys.onDownPressed: if (root.tracks.length) list.forceActiveFocus()
            TvButton { id: playButton; focus: true; icon: "play"; text: "Play"; primary: true; onActivated: root.play(-1, false) }
            TvButton { id: shuffleButton; icon: "shuffle"; text: "Shuffle"; visible: root.item.kind !== "show"; onActivated: root.play(-1, true) }
            TvButton { id: heart; icon: "heart"; visible: root.savable; checked: root.saved; Accessible.name: root.saved ? "Remove from your library" : "Save to your library"
                onActivated: { const on = !root.saved; Spot.save(root.item.uri, on, e => { if (root && !e) root.saved = on }) } }
        }
    }
    TvList {
        id: list
        anchors { left: parent.left; leftMargin: Theme.marginX + 570; right: parent.right; rightMargin: Theme.marginX; top: parent.top; topMargin: Theme.marginY; bottom: parent.bottom; bottomMargin: Theme.marginY }
        model: root.tracks.length
        spacing: 6
        clip: true
        onCurrentIndexChanged: if (currentIndex > count - 15) Qt.callLater(root.load)
        Keys.onLeftPressed: playButton.forceActiveFocus()
        delegate: SettingRow {
            id: line
            required property int index
            readonly property var entry: root.tracks[index] || ({})
            readonly property bool current: !!Player.item && Player.item.uri === entry.uri
            width: list.width
            kind: "info"
            hasMenu: true
            icon: current ? "waveform" : ""
            title: (current ? "" : (index + 1) + ".  ") + (entry.title || "")
            description: [entry.explicit ? "Explicit" : "", root.item.kind === "show" || root.item.kind === "album" && entry.subtitle === root.item.subtitle ? "" : entry.subtitle].filter(Boolean).join(" · ")
            value: entry.duration ? Spot.clock(entry.duration) : ""
            onActiveFocusChanged: if (activeFocus) list.currentIndex = index
            onActivated: root.play(index, false)
            onMenuRequested: root.app.menu(entry)
        }
    }
    Spinner { anchors.centerIn: list; visible: root.loading && !root.tracks.length }
    TvText { anchors.centerIn: list; width: list.width - 100; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WordWrap; muted: true; visible: !root.loading && !root.tracks.length; text: root.problem || "There is nothing in here." }
}
