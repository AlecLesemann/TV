import QtQuick
import TV.System
import TV.UI

// Rows of cards. `rows` is [{id, title, more, items}]; `more` is the id of the whole list.
TvList {
    id: root
    required property var app
    property var rows: []
    signal up()                            // from the first row
    signal looked(var item)                // the focus is on it
    // What is being watched is shown wide, films and shows upright, music and people square.
    function resumes(row) { return /continue|inprogress|ondeck/i.test(row.id) }
    function shape(row) {
        const i = row.items[0]
        if (resumes(row) || i.kind === "photo" || i.kind === "video") return "wide"
        return i.kind === "album" || i.kind === "track" || i.kind === "person" || i.kind === "folder" && !/:k\./.test(i.id) ? "square" : "poster"
    }
    function full(row) { return row.more ? row.items.concat([{id: row.more, kind: "folder", title: "See all", list: row.title, see: true}]) : row.items }

    model: KeyedModel { items: root.rows }
    spacing: 40
    cacheBuffer: 1200
    preferredHighlightBegin: 0
    preferredHighlightEnd: Math.min(600, height)
    highlightRangeMode: ListView.ApplyRange
    highlightMoveDuration: Theme.normal
    footer: Item { height: 80 }
    Keys.onUpPressed: event => { if (currentIndex <= 0) root.up(); else event.accepted = false }
    delegate: ContentRow {
        id: row
        required property int index
        required property var modelData
        readonly property string look: root.shape(modelData)
        readonly property int cardWidth: look === "wide" ? 384 : look === "square" ? 240 : 220
        width: root.width
        title: modelData.title
        items: root.full(modelData)
        itemHeight: cardWidth * (look === "wide" ? 9 / 16 : look === "square" ? 1 : 1.5) + 20 + Theme.caption * 2.6
        delegate: MediaCard {
            required property int index
            required property var modelData
            implicitWidth: row.cardWidth
            shape: row.look
            corner: modelData.kind === "person" ? width / 2 : Theme.radius
            item: modelData
            // An episode is known by its series.
            readonly property bool episode: modelData.kind === "episode" && !!modelData.show
            title: episode ? modelData.show : modelData.title
            subtitle: episode ? "S" + (modelData.season || 0) + " E" + (modelData.episode || 0) + "  ·  " + (modelData.position_ms > 0 ? Library.caption(modelData) : modelData.title) : Library.caption(modelData)
            icon: modelData.see ? "arrow-right" : Library.icon(modelData)
            hasMenu: !modelData.see && modelData.kind !== "person"
            onActivated: if (modelData.see) root.app.show({id: modelData.id, kind: "folder", title: modelData.list}); else root.app.show(modelData, "", root.resumes(row.modelData))
            onMenuRequested: root.app.menu(modelData, "")
            onFocusedChanged: if (focused) root.looked(modelData)
        }
    }
}
