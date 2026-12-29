import QtQuick
import TV.System
import TV.UI

// Unified search: apps and media as you type, then the same words inside installed services that support it.
FocusScope {
    id: root
    signal done()
    property string query: ""
    property var found: []
    readonly property var services: Tv.installed.filter(a => a.search_url)
    readonly property var rows: {
        const q = query.trim()
        const out = []
        if (!q) {
            for (const a of Tv.recentApps.slice(0, 3)) out.push(appRow(a, out.length ? "" : "Recent"))
            for (const m of Tv.recentMedia.slice(0, 4)) out.push({section: out.length ? "" : "Recent", title: m.title, subtitle: m.subtitle || "", image: m.poster || m.backdrop || "", icon: Tv.mediaIcon(m), run: () => Tv.openMedia(m)})
            return out
        }
        const apps = found.filter(r => r.provider === "apps"), media = found.filter(r => r.provider !== "apps")
        const add = (list, name) => list.forEach((r, i) => out.push({
            section: i ? "" : name, title: r.title, subtitle: r.subtitle || "", image: r.image || "", app: r.provider === "apps" ? Tv.app(r.id) : null,
            icon: "film-strip", run: () => Tv.open(r.action.app, r.action.options || {})}))
        if (media.length && (!apps.length || (media[0].score || 0) > (apps[0].score || 0))) { add(media, "Your media"); add(apps, "Apps") }
        else { add(apps, "Apps"); add(media, "Your media") }
        services.forEach((a, i) => out.push({section: i ? "" : "Search in", title: a.name, subtitle: "Look for “" + q + "”", app: a, icon: "magnifying-glass", image: "",
            run: () => Tv.open(a.id, {url: a.search_url.replace("{query}", encodeURIComponent(q))})}))
        return out
    }
    function appRow(a, section) { return {section: section, title: a.name, subtitle: "", image: "", app: a, icon: "", run: () => Tv.open(a.id)} }
    onQueryChanged: wait.restart()
    Timer { id: wait; interval: 120; onTriggered: { const q = root.query.trim(); if (!q) root.found = []; Tv.search(q, r => root.found = r) } }

    Keys.onPressed: event => {
        // A real keyboard types from anywhere on this screen.
        if (event.key === Qt.Key_Backspace) query = query.slice(0, -1)
        else if (event.text.length === 1 && event.text > " " && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier))) query += event.text
        else { event.accepted = false; return }
        event.accepted = true
    }

    Item {
        id: left
        x: Theme.marginX
        y: 110
        width: 560
        Row {
            id: field
            spacing: 20
            Icon { name: "magnifying-glass"; size: 52; color: Theme.textMuted; anchors.verticalCenter: parent.verticalCenter }
            TvText {
                kind: "title"
                width: Math.min(implicitWidth, 1500)
                elide: Text.ElideLeft
                text: root.query || "Search"
                dim: root.query === ""
            }
        }
        Keyboard {
            id: keys
            y: 130
            focus: true
            mode: "search"
            keySize: 80
            onTyped: s => root.query = (root.query + s).replace(/^ +/, "").slice(0, 80)
            onBackspace: root.query = root.query.slice(0, -1)
            onClear: root.query = ""
            Keys.onRightPressed: if (list.count > 0) list.forceActiveFocus()
        }
    }
    ListView {
        id: list
        anchors { left: parent.left; leftMargin: 760; right: parent.right; rightMargin: Theme.marginX - 20; top: parent.top; topMargin: 220; bottom: parent.bottom }
        clip: true
        model: root.rows
        keyNavigationEnabled: true
        boundsBehavior: Flickable.StopAtBounds
        highlightMoveDuration: Theme.fast
        preferredHighlightBegin: 60
        preferredHighlightEnd: height - 120
        highlightRangeMode: ListView.ApplyRange
        footer: Item { height: Theme.marginY }
        onModelChanged: currentIndex = 0
        onCountChanged: if (count === 0 && activeFocus) keys.forceActiveFocus()
        Keys.onLeftPressed: keys.forceActiveFocus()
        delegate: FocusScope {
            id: line
            required property int index
            required property var modelData
            width: list.width
            height: (modelData.section ? 64 : 0) + 112
            TvText { visible: line.modelData.section !== ""; x: 20; y: 12; text: line.modelData.section; kind: "caption"; font.weight: Font.Bold; dim: true }
            Focusable {
                id: hit
                focus: true
                y: line.modelData.section ? 64 : 0
                width: parent.width
                height: 104
                Accessible.name: line.modelData.title
                onActiveFocusChanged: if (activeFocus) list.currentIndex = line.index
                onActivated: { const run = line.modelData.run; root.done(); run() }
                Rectangle { anchors.fill: parent; radius: Theme.radius; color: Theme.focusFill; opacity: hit.focused ? 1 : 0 }
                Card {
                    x: 16
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !line.modelData.app
                    enabled: false
                    width: 128
                    showCaption: false
                    title: line.modelData.title
                    image: line.modelData.image
                    icon: line.modelData.icon || "film-strip"
                }
                AppTile {
                    x: 16
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !!line.modelData.app
                    enabled: false
                    width: 128
                    showName: false
                    app: line.modelData.app ? Object.assign({}, line.modelData.app, {state: "", name: "", installed: true, color: line.modelData.app.color || Theme.colorFor(line.modelData.app.name)}) : {}
                }
                Column {
                    anchors { left: parent.left; leftMargin: 172; right: parent.right; rightMargin: 28; verticalCenter: parent.verticalCenter }
                    TvText { width: parent.width; text: line.modelData.title; color: hit.focused ? Theme.focusText : Theme.text }
                    TvText { width: parent.width; visible: text !== ""; text: line.modelData.subtitle; kind: "caption"; color: hit.focused ? Theme.focusTextMuted : Theme.textDim }
                }
            }
        }
    }
    TvText {
        visible: list.count === 0
        x: 780
        y: 240
        width: 900
        wrapMode: Text.WordWrap
        muted: true
        text: root.query.trim() ? "Nothing on this TV matches “" + root.query.trim() + "”." : "Find apps, and films, shows and music in your library."
    }
}
