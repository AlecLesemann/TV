import QtQuick
import TV.System
import TV.UI

// A film or show: what it is, playing it, who is in it and what resembles it.
FocusScope {
    id: root
    required property var app
    required property var item
    property var d: ({})
    property bool loading: true
    readonly property var it: d.item || item
    readonly property bool isShow: it.kind === "show"
    readonly property var next: d.next || null
    readonly property var rows: [].concat(d.cast && d.cast.length ? [{id: "cast", title: "Cast", items: d.cast}] : [], d.related || [])
    readonly property bool down: list.activeFocus

    function load() {
        Library.service.json("Details", [item.id], (r, e) => {
            if (!root) return
            loading = false
            // Without the details, the film can still be played.
            if (!e) d = r
        })
    }
    Component.onCompleted: load()
    Connections { target: Library; function onChanged() { root.load() } function onHistory() { root.load() } }

    readonly property string facts: [it.year, it.rating, isShow ? d.seasons ? d.seasons + (d.seasons === 1 ? " season" : " seasons") : "" : it.duration_ms > 0 ? Clock.duration(it.duration_ms) : "",
        it.height >= 2000 ? "4K" : it.height >= 700 ? "HD" : "", (d.genres || []).slice(0, 3).join(", ")].filter(x => x).join("  ·  ")
    readonly property string scores: [d.critics ? "Critics " + Math.round(d.critics * 10) + "%" : "", d.audience ? "Audience " + Math.round(d.audience * 10) + "%" : ""].filter(x => x).join("  ·  ")
    function episodeName(e) { return "S" + (e.season || 0) + " E" + (e.episode || 0) }

    Backdrop { anchors.fill: parent; tint: Theme.colorFor(root.it.title); image: root.it.backdrop || ""; dimming: root.down ? 0.7 : 0.35; Behavior on dimming { NumberAnimation { duration: Theme.normal } } }
    Item {
        width: parent.width; height: parent.height
        y: root.down ? -620 : 0
        Behavior on y { NumberAnimation { duration: Theme.normal; easing.type: Theme.easing } }
        Card {
            id: art
            x: Theme.marginX; y: Theme.marginY + 20
            width: 360
            enabled: false
            shape: "poster"; showCaption: false
            title: root.it.title; image: root.it.poster || ""
            icon: root.isShow ? "television" : "film-strip"
        }
        Column {
            anchors { left: art.right; leftMargin: 64; right: parent.right; rightMargin: Theme.marginX; top: art.top }
            spacing: 16
            TvText { width: parent.width; kind: "title"; text: root.it.title; wrapMode: Text.WordWrap; maximumLineCount: 2 }
            TvText { width: parent.width; muted: true; text: root.facts; visible: text !== "" }
            TvText { width: parent.width; muted: true; text: root.scores; visible: text !== "" }
            TvText { width: parent.width; text: root.it.overview || root.d.tagline || ""; visible: text !== ""; wrapMode: Text.WordWrap; maximumLineCount: 5; lineHeight: 1.2 }
            TvText { width: parent.width; kind: "caption"; muted: true; text: (root.d.directors || []).length ? "Directed by " + root.d.directors.slice(0, 3).join(", ") : ""; visible: text !== "" }
            Item { width: 1; height: 4 }
            Row {
                id: buttons
                spacing: 20
                readonly property var all: [play, again, list_, seen]
                function step(d) { let i = all.findIndex(b => b.activeFocus) + d; while (i >= 0 && i < all.length && !all[i].visible) i += d; if (i >= 0 && i < all.length) all[i].forceActiveFocus() }
                Keys.onLeftPressed: step(-1)
                Keys.onRightPressed: step(1)
                Keys.onDownPressed: if (root.rows.length) list.forceActiveFocus()
                TvButton {
                    id: play
                    focus: true
                    icon: "play"; primary: true
                    readonly property var what: root.isShow ? root.next : root.it
                    text: !what ? "Watch" : (what.position_ms > 0 ? "Resume" : "Play") + (root.isShow ? " " + root.episodeName(what) : "")
                    onActivated: if (what) Library.play(what, root.isShow ? what.parent : ""); else root.app.episodes(root.it)
                }
                TvButton { id: again; visible: !root.isShow && root.it.position_ms > 0; icon: "arrow-counter-clockwise"; text: "Start over"; onActivated: Library.play(root.it, "", {restart: true}) }
                TvButton { id: list_; visible: root.isShow; icon: "list-bullets"; text: "Episodes"; onActivated: root.app.episodes(root.it) }
                TvButton { id: seen; icon: root.it.watched ? "check-circle" : "circle"; text: root.it.watched ? "Watched" : "Mark as watched"; checked: root.it.watched === true; onActivated: root.app.setWatched(root.it, !root.it.watched) }
            }
            TvText { visible: text !== ""; kind: "caption"; muted: true; text: play.what && play.what.position_ms > 0 ? Library.caption(play.what) : root.isShow && root.next ? root.next.title : "" }
        }
        RowList {
            id: list
            x: 0; y: 700
            width: parent.width; height: root.height - 80
            app: root.app
            rows: root.rows
            onUp: buttons.all.find(b => b.visible).forceActiveFocus()
        }
    }
    Spinner { anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 120 } visible: root.loading }
}
