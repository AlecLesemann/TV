import QtQuick
import TV.UI

// Every app: installed ones first, then those that can be added.
FocusScope {
    id: root
    property AppFlow flow
    signal navigate(string page, var properties)
    property color tint: "#24407a"
    readonly property string backdropImage: ""
    readonly property real dimming: 0.3
    readonly property int columns: 6
    readonly property real tileWidth: (width - 2 * Theme.marginX - (columns - 1) * 28) / columns
    readonly property var groups: {
        const kids = Tv.profile && Tv.profile.kids
        const out = [{title: "Installed", apps: Tv.installed}]
        const names = {video: "Watch", music: "Listen", games: "Play", tools: "Tools", system: "System"}
        if (!kids)
            for (const c of Object.keys(names)) {
                const list = Tv.available.filter(a => (a.category || "tools") === c)
                if (list.length) out.push({title: "Get more to " + names[c].toLowerCase(), apps: list})
            }
        const labels = {"Get more to tools": "More tools", "Get more to system": "More for the system"}
        return out.map(g => ({title: labels[g.title] || g.title, apps: g.apps})).filter(g => g.apps.length)
    }
    // One flat list of rows; `cell` keeps the column when moving between rows.
    readonly property var rows: {
        const out = []
        for (const g of groups)
            for (let i = 0; i < g.apps.length; i += columns)
                out.push({title: i === 0 ? g.title : "", apps: g.apps.slice(i, i + columns)})
        return out
    }
    property string focusedId: ""
    property int cell: 0

    // Keep the same app selected when the lists change (after an install, for example).
    onRowsChanged: Qt.callLater(restore)
    function restore() {
        for (let r = 0; r < rows.length; r++) {
            const c = rows[r].apps.findIndex(a => a.id === focusedId)
            if (c >= 0) { list.currentIndex = r; cell = c; break }
        }
        list.currentIndex = Math.max(0, Math.min(list.currentIndex, rows.length - 1))
    }

    TvText { id: heading; x: Theme.marginX; y: Theme.marginY; text: "Apps"; kind: "title" }
    ListView {
        id: list
        anchors { fill: parent; topMargin: 150 }
        clip: true
        focus: true
        model: root.rows
        currentIndex: 0
        preferredHighlightBegin: 40
        preferredHighlightEnd: height - 60
        highlightRangeMode: ListView.ApplyRange
        highlightMoveDuration: Theme.normal
        cacheBuffer: 1200
        header: Item { height: 12 }
        footer: Item { height: Theme.marginY }
        delegate: FocusScope {
            id: line
            required property int index
            required property var modelData
            width: list.width
            height: strip.height + (modelData.title ? 74 : 0) + 28
            TvText { visible: line.modelData.title !== ""; x: Theme.marginX; y: 8; text: line.modelData.title; kind: "heading"; muted: !line.activeFocus }
            Row {
                id: strip
                x: Theme.marginX
                y: line.modelData.title ? 74 : 0
                spacing: 28
                Repeater {
                    id: cells
                    model: line.modelData.apps
                    AppTile {
                        id: tile
                        required property int index
                        required property var modelData
                        width: root.tileWidth
                        app: modelData
                        focus: index === Math.min(root.cell, cells.count - 1)
                        progress: Tv.progress[modelData.id] === undefined ? -1 : Tv.progress[modelData.id]
                        onActivated: modelData.installed ? Tv.open(modelData.id) : root.flow.showDetails(modelData)
                        onMenuRequested: root.flow.menu(modelData, false)
                        onFocusedChanged: if (focused) {
                            root.cell = index
                            root.focusedId = modelData.id
                            root.tint = tint
                            list.currentIndex = line.index
                        }
                        Keys.onLeftPressed: if (index > 0) cells.itemAt(index - 1).forceActiveFocus()
                        Keys.onRightPressed: if (index < cells.count - 1) cells.itemAt(index + 1).forceActiveFocus()
                    }
                }
            }
        }
    }
    EmptyState {
        anchors.centerIn: parent
        visible: root.rows.length === 0
        icon: "squares-four"
        title: "No apps yet"
        message: "The app service hasn't answered. This page fills in when it does."
    }
}
