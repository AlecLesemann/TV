import QtQuick
import TV.System
import TV.UI

FocusScope {
    id: root
    property AppFlow flow
    signal navigate(string page, var properties)
    property color tint: Theme.glow
    property string backdropImage: ""
    readonly property real dimming: Math.min(1, view.contentY / 700)
    // The viewer picks the layout and can hide rows, in Settings.
    readonly property string layout: Settings.values["look.layout"] || "featured"
    // Kept as text: `order` must change only when these do, not with every other setting.
    readonly property string hidden: JSON.stringify(Settings.values["home.hidden_rows"] || [])
    readonly property var order: {
        const rows = [["watching", watching], ["recent", recentRow], ["opened", opened], ["suggested", suggestedRow], ["discover", discover]]
        const skip = JSON.parse(hidden)
        const rest = rows.filter(r => skip.indexOf(r[0]) < 0).map(r => r[1])
        if (layout === "apps") return [top, info, appRow].concat(rest)
        if (layout === "wall") return [top, info, wall].concat(rest)
        if (layout === "clock") return [top, info, face, appRow].concat(rest)
        return rest[0] === watching ? [top, info, hero, watching, appRow].concat(rest.slice(1)) : [top, info, hero, appRow].concat(rest)
    }
    readonly property var sections: order.filter(s => s !== face && s !== info)      // the ones that take the focus
    readonly property Item first: sections[1]                          // where the page opens
    property int current: 0                       // index into `sections`
    function at(s) { return sections.indexOf(s) }
    function here(s, item) { const i = at(s); if (i >= 0) { current = i; colour(item) } }
    onSectionsChanged: Qt.callLater(() => { if (activeFocus) select(usable(first) ? 1 : 0); else current = 1 })

    // Sections stand under each other in `order`; those left out have no place and are not shown.
    function has(s) { return order.indexOf(s) >= 0 }
    function yOf(s) {
        let y = 0
        for (const o of order) {
            if (o === s) return y
            y += o.height + (o === top && first !== hero ? 56 : 0)
        }
        return y
    }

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
        if (s === top || s === first && !s.focusY) return 0
        const y = s.y + column.y + (s.focusY || 0)
        return Math.max(0, Math.min(view.contentHeight - view.height, y - (s === firstRow() ? 470 : 330)))
    }
    function firstRow() { return first === hero ? sections.slice(2).find(s => usable(s)) || null : null }
    function colour(item) {
        if (!item) return
        if (item.color !== undefined && item.id !== undefined) { tint = item.color || Theme.colorFor(item.name || ""); backdropImage = "" }
        else { tint = Theme.colorFor(item.title || ""); backdropImage = item.backdrop || "" }
    }
    Component.onCompleted: { current = 1; first.focus = true }
    // Mouse focus and data changes can move the focus without going through select().
    onActiveFocusChanged: if (activeFocus && !usable(sections[current])) select(1)
    Keys.onUpPressed: event => event.accepted = move(-1)
    Keys.onDownPressed: event => event.accepted = move(1)
    Keys.onBackPressed: event => {
        if (event.isAutoRepeat) return
        if (current !== 1) { if (first === hero) hero.focusFirst(); select(1) }
    }

    Flickable {
        id: view
        anchors.fill: parent
        contentHeight: column.height + column.y + Theme.marginY
        interactive: false
        contentY: root.restingY(root.sections[root.current])
        Behavior on contentY { NumberAnimation { duration: Theme.normal * 1.3; easing.type: Theme.easing } }

        Item {
            id: column
            width: parent.width
            y: Theme.marginY
            height: root.yOf(null)
            TopBar {
                id: top
                width: parent.width
                y: 0
                onNavigate: page => { if (page !== "home") root.navigate(page, {}); else root.select(1) }
                onOverlay: name => shell.show(name)
                onActiveFocusChanged: if (activeFocus) root.current = 0
            }
            HomeInfo {
                id: info
                y: root.yOf(this)
                width: parent.width
            }
            Hero {
                id: hero
                y: root.yOf(this)
                visible: root.has(this)
                enabled: visible
                width: parent.width
                height: 500 - (info.height ? info.height - 6 : 0) + Math.max(0, Theme.textScale - 1) * 260
                flow: root.flow
                onActiveFocusChanged: if (activeFocus) { root.current = 1; show() }
                onFeatureChanged: if (root.first === hero && (activeFocus || root.current < 2)) show()
                function show() { root.tint = feature.tint; root.backdropImage = feature.backdrop }
                paused: root.current > 1 || !root.activeFocus
                onBrowse: root.navigate("apps", {})
                onDetails: id => root.navigate("app", {appId: id})
            }
            AppWall {
                id: wall
                y: root.yOf(this)
                width: parent.width
                present: count > 0 && root.has(this)
                flow: root.flow
                onHere: item => root.here(wall, item)
            }
            BigClock {
                id: face
                y: root.yOf(this)
                x: Theme.marginX
                visible: root.has(this)
            }
            MediaRow {
                id: watching
                y: root.yOf(this)
                present: count > 0 && root.has(this)
                title: "Continue watching"
                items: Tv.continueWatching
                onHere: item => root.here(watching, item)
            }
            AppRow {
                id: appRow
                y: root.yOf(this)
                present: count > 0 && root.has(this)
                title: "Your apps"
                items: Tv.homeApps
                flow: root.flow
                reorderable: root.has(this)
                onHere: item => root.here(appRow, item)
            }
            MediaRow {
                id: recentRow
                y: root.yOf(this)
                present: count > 0 && root.has(this)
                title: "Recently watched"
                items: Tv.recentMedia
                onHere: item => root.here(recentRow, item)
            }
            AppRow {
                id: opened
                y: root.yOf(this)
                title: "Recently opened"
                items: Tv.recentApps
                present: Tv.recentApps.length > 1 && root.has(this)
                flow: root.flow
                onHere: item => root.here(opened, item)
            }
            MediaRow {
                id: suggestedRow
                y: root.yOf(this)
                present: count > 0 && root.has(this)
                title: "From your library"
                items: Tv.suggested
                onHere: item => root.here(suggestedRow, item)
            }
            AppRow {
                id: discover
                y: root.yOf(this)
                title: "Get more apps"
                items: Tv.available
                present: Tv.available.length > 0 && root.has(this) && !(Tv.profile && Tv.profile.kids)
                flow: root.flow
                onHere: item => root.here(discover, item)
            }
        }
    }
    // A row that empties while focused hands the focus to the featured area.
    Connections {
        target: root.current > 1 ? root.sections[root.current] : null
        function onPresentChanged() { if (!root.usable(root.sections[root.current])) root.select(1) }
    }
}
