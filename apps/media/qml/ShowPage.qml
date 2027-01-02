import QtQuick
import TV.System
import TV.UI

// A show: seasons on the left, episodes on the right.
FocusScope {
    id: root
    required property var app
    required property var item             // the show, or one season of it
    property var show: item
    property var seasons: []
    property int season: 0
    property var episodes: []
    property bool placed: false            // the first focus has been set

    function load() {
        if (item.kind === "season" && item.parent && show === item) {
            Library.service.json("Get", [item.parent], (s, e) => { if (!e) { show = s; loadSeasons() } else { seasons = [item]; loadEpisodes() } })
        } else loadSeasons()
    }
    function loadSeasons() {
        Library.service.json("Browse", [show.id, 0, 200], (r, e) => {
            if (e) return
            const v = r.items.filter(i => i.kind === "season")
            const first = seasons.length === 0
            // Some servers list the episodes of a short show directly.
            if (!v.length) { seasons = [Object.assign({}, show, {title: "Episodes"})]; season = 0; loadEpisodes(); return }
            seasons = v
            if (first) {
                const mine = v.findIndex(s => s.id === item.id), open = v.findIndex(s => !s.watched && s.season !== 0)
                season = mine >= 0 ? mine : Math.max(0, open)
            }
            loadEpisodes()
        })
    }
    function loadEpisodes() {
        const s = seasons[season]
        if (!s) return
        Library.service.json("Browse", [s.id, 0, 500], (r, e) => {
            if (e || s !== seasons[season]) return
            episodes = r.items
            if (placed || !episodes.length) return
            placed = true
            // Start at the episode to watch next.
            const next = episodes.findIndex(x => x.position_ms > 0 || !x.watched)
            list.currentIndex = Math.max(0, next)
            list.positionViewAtIndex(list.currentIndex, ListView.Contain)
            if (root.activeFocus) list.forceActiveFocus()
        })
    }
    Component.onCompleted: load()
    Connections { target: Library; function onChanged() { root.load() } function onHistory() { root.loadEpisodes() } }

    Backdrop { anchors.fill: parent; tint: Theme.colorFor(root.show.title); image: root.show.backdrop || ""; dimming: 0.4 }
    TvText { id: title; x: Theme.marginX; y: Theme.marginY; width: parent.width - 2 * x; kind: "title"; text: root.show.title }
    TvText { x: Theme.marginX; anchors.top: title.bottom; width: 1100; muted: true; wrapMode: Text.WordWrap; maximumLineCount: 2; text: root.show.overview || "" }

    TvList {
        id: seasonList
        x: Theme.marginX - 20; y: 240
        width: 380; height: parent.height - y
        model: root.seasons
        spacing: 8
        currentIndex: root.season
        delegate: SettingRow {
            required property int index
            required property var modelData
            width: seasonList.width
            kind: "plain"
            title: modelData.title
            icon: index === root.season ? "play" : ""
            onActiveFocusChanged: if (activeFocus && index !== root.season) { seasonList.currentIndex = index; root.season = index; root.placed = true; list.currentIndex = 0; root.loadEpisodes() }
            onActivated: list.forceActiveFocus()
        }
        Keys.onRightPressed: if (root.episodes.length) list.forceActiveFocus()
    }
    TvList {
        id: list
        anchors { left: seasonList.right; leftMargin: 56; right: parent.right; rightMargin: Theme.marginX; top: seasonList.top; bottom: parent.bottom }
        focus: true
        model: root.episodes.length
        spacing: 16
        clip: true
        highlightMoveDuration: Theme.normal
        preferredHighlightBegin: 0; preferredHighlightEnd: height - 200
        highlightRangeMode: ListView.ApplyRange
        footer: Item { height: 60 }
        Keys.onLeftPressed: seasonList.forceActiveFocus()
        delegate: Focusable {
            id: line
            required property int index
            readonly property var entry: root.episodes[index] || ({})
            width: list.width
            height: 180
            hasMenu: true
            onActivated: Library.play(entry, root.seasons[root.season].id)
            onMenuRequested: root.app.menu(entry, root.seasons[root.season].id)
            onActiveFocusChanged: if (activeFocus) list.currentIndex = index
            Accessible.name: entry.title || ""
            Rectangle { anchors.fill: parent; radius: Theme.radius; color: line.focused ? Theme.focusFill : Theme.surface; border.width: line.focused ? Theme.focusBorder : 0; border.color: Theme.ringColor }
            RoundedImage { id: still; x: 12; y: 12; width: 277; height: 156; source: line.entry.poster || "" }
            ProgressLine { visible: Library.progress(line.entry) > 0; value: Library.progress(line.entry); anchors { left: still.left; right: still.right; bottom: still.bottom; margins: 10 } }
            Column {
                anchors { left: still.right; leftMargin: 32; right: mark.left; rightMargin: 24; verticalCenter: parent.verticalCenter }
                spacing: 4
                TvText { width: parent.width; text: (line.entry.episode ? line.entry.episode + ". " : "") + (line.entry.title || ""); color: line.focused ? Theme.focusText : Theme.text }
                TvText {
                    width: parent.width; kind: "caption"; color: line.focused ? Theme.focusTextMuted : Theme.textMuted
                    text: line.entry.position_ms > 0 ? Library.caption(line.entry) : line.entry.duration_ms > 0 ? Clock.duration(line.entry.duration_ms) : ""
                }
                TvText { width: parent.width; kind: "caption"; color: line.focused ? Theme.focusTextMuted : Theme.textDim; text: line.entry.overview || ""; visible: text !== ""; wrapMode: Text.WordWrap; maximumLineCount: 2 }
            }
            Icon { id: mark; visible: line.entry.watched === true; name: "check-circle"; filled: true; color: line.focused ? Theme.focusTextMuted : Theme.textDim; anchors { right: parent.right; rightMargin: 32; verticalCenter: parent.verticalCenter } }
        }
    }
    Spinner { anchors.centerIn: list; visible: root.episodes.length === 0 }
}
