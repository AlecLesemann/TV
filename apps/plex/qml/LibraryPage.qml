import QtQuick
import TV.UI

// One library: what the server suggests, everything in it, and its collections.
FocusScope {
    id: root
    required property var app
    required property var library
    readonly property string kind: (/:s\.(\w+)\./.exec(library.id) || [])[1] || ""
    readonly property string key: library.id.split(".").pop()
    readonly property bool video: kind === "movie" || kind === "show"
    property string tab: "start"
    property string sort: ""
    property bool unwatched: false
    readonly property var sorts: [{id: "", text: "By title"}, {id: "added", text: "Newest first"}, {id: "released", text: "By release date"}].concat(video ? [{id: "rated", text: "Best rated"}] : [])
    readonly property string listId: tab === "collections" ? library.id.replace(/:s\..*$/, ":c." + key) : library.id + (sort ? "~" + sort : "") + (unwatched ? "~unwatched" : "")
    function focusTabs() { bar.at(Math.max(0, bar.tabs.findIndex(t => t.id === root.tab))).forceActiveFocus() }

    Loader {
        id: page
        anchors.fill: parent
        focus: true
        sourceComponent: root.tab === "start" ? start : list
        onLoaded: item.focus = true
    }
    Component { id: start; RowsPage { app: root.app; rowsId: root.library.id; inset: 160; onUp: root.focusTabs() } }
    Component {
        id: list
        FocusScope {
            property string id: root.listId
            onIdChanged: { grid.active = false; grid.active = true }
            Loader {
                id: grid
                anchors.fill: parent
                focus: true
                sourceComponent: GridPage { focus: true; app: root.app; embedded: true; item: ({id: root.listId, title: root.library.title}); emptyText: root.unwatched ? "You have watched everything here." : root.tab === "collections" ? "Collections that you make in Plex appear here." : "Nothing in here yet." }
            }
            Keys.onUpPressed: root.focusTabs()
        }
    }
    Row {
        id: bar
        readonly property var tabs: [{id: "start", text: "For you"}, {id: "all", text: "All"}].concat(root.kind === "photo" ? [] : [{id: "collections", text: "Collections"}])
        readonly property int count: tabs.length + (sortButton.visible ? 1 : 0) + (newButton.visible ? 1 : 0)
        function at(i) { return i < tabs.length ? buttons.itemAt(i) : i === tabs.length ? sortButton : newButton }
        function step(d) { for (let i = 0; i < count; i++) if (at(i).activeFocus) { const n = i + d; if (n >= 0 && n < count) at(n).forceActiveFocus(); return n >= 0 } return false }
        x: Theme.marginX; y: Theme.marginY - 6
        spacing: 20
        Keys.onLeftPressed: event => { event.accepted = step(-1) }
        Keys.onRightPressed: step(1)
        Keys.onDownPressed: page.forceActiveFocus()
        Repeater {
            id: buttons
            model: bar.tabs
            TvButton { required property var modelData; text: modelData.text; checked: root.tab === modelData.id; onActivated: root.tab = modelData.id }
        }
        Item { width: 20; height: 1; visible: sortButton.visible }
        TvButton { id: sortButton; visible: root.tab === "all"; icon: "sort-ascending"; text: root.sorts.find(s => s.id === root.sort).text
            onActivated: choose.choose("Sort", root.sorts.map(s => ({text: s.text, run: () => root.sort = s.id})), root.sorts.findIndex(s => s.id === root.sort)) }
        TvButton { id: newButton; visible: root.tab === "all" && root.video; icon: root.unwatched ? "check-square" : "square"; text: "Not watched yet"; checked: root.unwatched; onActivated: root.unwatched = !root.unwatched }
    }
    Dialog { id: choose; onChosen: (i, o) => o.run() }
}
