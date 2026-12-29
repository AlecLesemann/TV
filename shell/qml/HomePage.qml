import QtQuick
import TV.System
import TV.UI

FocusScope {
    id: root
    property AppFlow flow
    signal navigate(string page, var properties)
    property color tint: "#24407a"
    property string backdropImage: ""
    readonly property real dimming: Math.min(1, view.contentY / 700)
    property int current: 0                       // index into `sections`
    readonly property var sections: [top, hero, watching, appRow, recentRow, opened, suggestedRow, discover]

    function usable(s) { return s.present !== false }
    function move(step) {
        for (let i = current + step; i >= 0 && i < sections.length; i += step) {
            if (usable(sections[i])) { select(i); return true }
        }
        return false
    }
    function select(i) {
        current = i
        sections[i].forceActiveFocus()
    }
    // Where the page rests for a section: the first screen stays put, later rows sit a little above the middle.
    function restingY(s) {
        if (s === top || s === hero) return 0
        const y = s.y + column.y
        return Math.max(0, Math.min(view.contentHeight - view.height, y - (s === firstRow() ? 470 : 330)))
    }
    function firstRow() { return sections.slice(2).find(s => usable(s)) || null }
    function colour(item) {
        if (!item) return
        if (item.color !== undefined && item.id !== undefined) { tint = item.color || Theme.colorFor(item.name || ""); backdropImage = "" }
        else { tint = Theme.colorFor(item.title || ""); backdropImage = item.backdrop || "" }
    }
    Component.onCompleted: { current = 1; hero.focus = true }
    // Mouse focus and data changes can move the focus without going through select().
    onActiveFocusChanged: if (activeFocus && !usable(sections[current])) select(1)
    Keys.onUpPressed: event => event.accepted = move(-1)
    Keys.onDownPressed: event => event.accepted = move(1)
    Keys.onBackPressed: event => {
        if (event.isAutoRepeat) return
        if (current !== 1) { hero.focusFirst(); select(1) }
    }

    Flickable {
        id: view
        anchors.fill: parent
        contentHeight: column.height + column.y + Theme.marginY
        interactive: false
        contentY: root.restingY(root.sections[root.current])
        Behavior on contentY { NumberAnimation { duration: Theme.normal * 1.3; easing.type: Theme.easing } }

        Column {
            id: column
            width: parent.width
            y: Theme.marginY
            TopBar {
                id: top
                width: parent.width
                onNavigate: page => { if (page !== "home") root.navigate(page, {}); else root.select(1) }
                onOverlay: name => shell.show(name)
                onActiveFocusChanged: if (activeFocus) root.current = 0
            }
            Hero {
                id: hero
                width: parent.width
                height: 500 + Math.max(0, Theme.textScale - 1) * 260
                flow: root.flow
                onActiveFocusChanged: if (activeFocus) { root.current = 1; show() }
                onFeatureChanged: if (activeFocus || root.current < 2) show()
                function show() { root.tint = feature.tint; root.backdropImage = feature.backdrop }
                paused: root.current > 1 || !root.activeFocus
                onBrowse: root.navigate("apps", {})
                onDetails: id => root.navigate("app", {appId: id})
            }
            MediaRow {
                id: watching
                title: "Continue watching"
                items: Tv.continueWatching
                onHere: item => { root.current = 2; root.colour(item) }
            }
            AppRow {
                id: appRow
                title: "Your apps"
                items: Tv.installed
                flow: root.flow
                reorderable: true
                onHere: item => { root.current = 3; root.colour(item) }
            }
            MediaRow {
                id: recentRow
                title: "Recently watched"
                items: Tv.recentMedia
                onHere: item => { root.current = 4; root.colour(item) }
            }
            AppRow {
                id: opened
                title: "Recently opened"
                items: Tv.recentApps
                present: Tv.recentApps.length > 1
                flow: root.flow
                onHere: item => { root.current = 5; root.colour(item) }
            }
            MediaRow {
                id: suggestedRow
                title: "From your library"
                items: Tv.suggested
                onHere: item => { root.current = 6; root.colour(item) }
            }
            AppRow {
                id: discover
                title: "Get more apps"
                items: Tv.available
                present: Tv.available.length > 0 && !(Tv.profile && Tv.profile.kids)
                flow: root.flow
                onHere: item => { root.current = 7; root.colour(item) }
            }
        }
    }
    // A row that empties while focused hands the focus to the featured area.
    Connections {
        target: root.current > 1 ? root.sections[root.current] : null
        function onPresentChanged() { if (!root.usable(root.sections[root.current])) root.select(1) }
    }
}
