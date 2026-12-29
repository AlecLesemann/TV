import QtQuick
import TV.UI

FocusScope {
    id: root
    required property var app
    required property var item
    property var tracks: []
    function load() { Library.service.json("Browse", [item.id, 0, 500], (r, e) => { if (!e) tracks = r.items }) }
    Component.onCompleted: load()
    Connections { target: Library; function onChanged() { root.load() } }
    function time(ms) { const s = Math.round(ms / 1000); return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0") }

    Backdrop { anchors.fill: parent; tint: Theme.colorFor(root.item.title); dimming: 0.2 }
    Column {
        x: Theme.marginX
        anchors.verticalCenter: parent.verticalCenter
        width: 480
        spacing: 20
        Rectangle {
            width: 480; height: 480; radius: Theme.radiusLarge; color: Theme.surface
            Icon { anchors.centerIn: parent; name: "vinyl-record"; size: 180; filled: true; color: Theme.textDim }
            RoundedImage { anchors.fill: parent; radius: Theme.radiusLarge; source: root.item.poster || "" }
        }
        TvText { width: parent.width; kind: "heading"; text: root.item.title; wrapMode: Text.WordWrap; maximumLineCount: 2 }
        TvText { width: parent.width; muted: true; text: [root.item.artist, root.item.year].filter(x => x).join(" · ") }
        Row {
            spacing: 20
            Keys.onRightPressed: event => { if (shuffle.activeFocus) list.forceActiveFocus(); else shuffle.forceActiveFocus() }
            Keys.onLeftPressed: play.forceActiveFocus()
            TvButton { id: play; icon: "play"; text: "Play"; primary: true; enabled: root.tracks.length > 0; onActivated: Library.play(root.tracks[0], root.item.id) }
            TvButton { id: shuffle; icon: "shuffle"; text: "Shuffle"; enabled: root.tracks.length > 0; onActivated: Library.play(root.tracks[Math.floor(Math.random() * root.tracks.length)], root.item.id, {shuffle: true}) }
        }
    }
    ListView {
        id: list
        anchors { left: parent.left; leftMargin: Theme.marginX + 570; right: parent.right; rightMargin: Theme.marginX; top: parent.top; topMargin: Theme.marginY; bottom: parent.bottom; bottomMargin: Theme.marginY }
        focus: true
        model: root.tracks
        spacing: 6
        clip: true
        keyNavigationEnabled: true
        highlightMoveDuration: Theme.fast
        Keys.onLeftPressed: play.forceActiveFocus()
        delegate: SettingRow {
            required property int index
            required property var modelData
            width: list.width
            kind: "info"
            title: (index + 1) + ".  " + modelData.title
            description: modelData.artist && modelData.artist !== root.item.artist ? modelData.artist : ""
            value: modelData.duration_ms > 0 ? root.time(modelData.duration_ms) : ""
            onActiveFocusChanged: if (activeFocus) list.currentIndex = index
            onActivated: Library.play(modelData, root.item.id)
        }
    }
}
