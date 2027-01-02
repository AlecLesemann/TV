import QtQuick
import TV.UI
import TV.Spotify

RowsPage {
    id: root
    required property var item
    property var _found: ({})
    inset: 330
    here: item
    emptyText: "Spotify lists nothing for this artist here."
    function load() {
        problem = ""; loading = true
        let left = 3
        const done = name => (v, e) => {
            if (!root) return
            if (e) problem = e.message; else _found[name] = v
            if (--left) return
            rows = [["songs", "Songs"], ["albums", "Albums"], ["singles", "Singles and EPs"]].filter(r => (_found[r[0]] || []).length).map(r => ({id: r[0], title: r[1], items: _found[r[0]]}))
            loading = false
        }
        Spot.songsOf(item, done("songs")); Spot.albumsOf(item, "album", done("albums")); Spot.albumsOf(item, "single", done("singles"))
    }
    Component.onCompleted: load()
    onRetry: load()
    onUp: play.forceActiveFocus()

    Row {
        x: Theme.marginX; y: Theme.marginY
        spacing: 40
        RoundedImage { width: 220; height: 220; radius: 8; source: root.item.large || root.item.image || "" }
        Column {
            anchors.verticalCenter: parent.verticalCenter
            spacing: 24
            TvText { width: 1300; kind: "title"; text: root.item.title }
            Row {
                spacing: 20
                Keys.onDownPressed: if (root.rows.length) root.focusRows()
                TvButton { id: play; icon: "play"; text: "Play"; primary: true; onActivated: { Player.play(root.item.uri, false); root.app.showNow() } Keys.onRightPressed: shuffle.forceActiveFocus() }
                TvButton { id: shuffle; icon: "shuffle"; text: "Shuffle"; onActivated: { Player.play(root.item.uri, true); root.app.showNow() } Keys.onLeftPressed: play.forceActiveFocus() }
            }
        }
    }
}
