import QtQuick

Rows {
    id: root
    loading: Titles.loading || !Titles.ready
    problem: Titles.problem
    emptyTitle: "The list of titles can't be shown"
    emptyAction: "Open " + Titles.me.name
    onRetry: app.openSite(Titles.me.home)
    // Titles arrive in two waves. The second one waits for the next visit if the viewer is already moving through the rows.
    function compose() { if (Titles.ready && !Titles.loading) rows = Titles.rows() }
    Component.onCompleted: { compose(); if (Titles.key) Titles.loadFilms(() => {}) }
    Connections {
        target: Titles
        function onRevisionChanged() { if (!root.touched) root.compose() }
        function onReadyChanged() { root.compose(); if (Titles.key) Titles.loadFilms(() => {}) }
        function onSavedChanged() { root.compose() }
        function onOpenedChanged() { root.compose() }
    }
}
