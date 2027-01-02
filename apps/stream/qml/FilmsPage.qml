import QtQuick
import TV.UI

// Films need a key from TMDB. Without one: the service's own film page, and the way to get a key.
FocusScope {
    id: root
    required property var app
    property bool loading: true
    property string problem
    function load() { if (!Titles.key) return; loading = true; problem = ""; Titles.loadFilms(p => { if (!root) return; loading = false; problem = p }) }
    Component.onCompleted: load()
    Connections { target: Titles; function onKeyChanged() { root.load() } }

    Loader {
        anchors.fill: parent
        focus: true
        sourceComponent: Titles.key ? rows : none
        onLoaded: { item.focus = true; if (root.activeFocus) item.forceActiveFocus() }
    }
    Component { id: rows; Rows { app: root.app; rows: Titles.films || []; loading: root.loading; problem: root.problem; emptyTitle: "No films to show"; onRetry: root.load() } }
    Component {
        id: none
        FocusScope {
            Backdrop { anchors.fill: parent; tint: Titles.me.tint; dimming: 0.35 }
            Column {
                anchors.centerIn: parent
                width: 1100
                spacing: 28
                TvText { kind: "title"; text: "Films on " + Titles.me.name }
                TvText { width: parent.width; wrapMode: Text.WordWrap; muted: true; lineHeight: 1.3
                    text: Titles.me.name + " shows its films on its own page. To see them here with posters, give this TV a free key from TMDB, a film database: make an account at themoviedb.org, then Settings > API > API Key. One key serves all four streaming apps." }
                TvButton { id: open; focus: true; primary: true; icon: "play"; text: "Open " + Titles.me.name; onActivated: root.app.openSite(Titles.me.films || Titles.me.home); Keys.onDownPressed: give.forceActiveFocus() }
                TvButton { id: give; icon: "key"; text: "Enter a TMDB key"; onActivated: root.app.askKey(); Keys.onUpPressed: open.forceActiveFocus() }
            }
        }
    }
}
