import QtQuick
import TV.System
import TV.UI

FocusScope {
    id: root
    required property var app
    required property var item
    property var more: ({cast: []})
    readonly property bool direct: app.address(item).direct
    readonly property int minutes: more.minutes || item.minutes || 0
    readonly property var genres: more.genres || item.genres.filter((g, n, l) => l.indexOf(g) === n)
    Component.onCompleted: Titles.details(item, d => { if (root) more = d })

    Backdrop { anchors.fill: parent; tint: Theme.colorFor(root.item.title); image: root.more.back || ""; dimming: 0.35 }
    Item {
        id: top
        x: Theme.marginX; y: Theme.marginY + 30
        width: parent.width - 2 * Theme.marginX; height: 560
        RoundedImage { id: poster; width: 360; height: 540; source: root.item.image; visible: root.item.image !== "" }
        Column {
            x: poster.visible ? 420 : 0
            width: 1080
            spacing: 22
            TvText { width: parent.width; kind: "title"; text: root.item.title; wrapMode: Text.WordWrap; maximumLineCount: 2 }
            TvText {
                width: parent.width; muted: true
                text: [root.item.year + (root.item.until && root.item.until !== root.item.year ? "–" + root.item.until : ""), root.more.seasons ? root.more.seasons + (root.more.seasons === 1 ? " season" : " seasons") : "",
                       root.minutes ? (root.minutes >= 60 ? Math.floor(root.minutes / 60) + " h " : "") + (root.minutes % 60 ? root.minutes % 60 + " min" : "") : "", root.genres.slice(0, 3).join(", "), root.item.rating ? "★ " + root.item.rating : ""].filter(Boolean).join("  ·  ")
            }
            TvText { width: parent.width; text: root.item.text || "No description."; font.weight: Font.Medium; muted: true; wrapMode: Text.WordWrap; lineHeight: 1.25; maximumLineCount: 6 }
            Row {
                spacing: 20
                TvButton {
                    id: play
                    focus: true; primary: true
                    icon: root.direct ? "play" : "magnifying-glass"
                    text: root.direct ? "Watch on " + Titles.me.name : "Find on " + Titles.me.name
                    onActivated: root.app.watch(root.item)
                    Keys.onRightPressed: save.forceActiveFocus()
                    Keys.onDownPressed: if (root.more.cast.length) cast.forceActiveFocus()
                }
                TvButton {
                    id: save
                    readonly property bool on: Titles.saved.some(s => s.id === root.item.id)
                    icon: on ? "check" : "plus"; text: on ? "Saved" : "Save"
                    onActivated: Titles.toggleSaved(root.item)
                    Keys.onLeftPressed: play.forceActiveFocus()
                    Keys.onDownPressed: if (root.more.cast.length) cast.forceActiveFocus()
                }
            }
        }
    }
    ContentRow {
        id: cast
        visible: root.more.cast.length > 0
        y: 680
        width: parent.width
        title: "Cast"
        items: root.more.cast
        itemHeight: 180 + 20 + Theme.caption * 2.6
        Keys.onUpPressed: play.forceActiveFocus()
        delegate: Card {
            required property int index
            required property var modelData
            implicitWidth: 180
            shape: "square"
            icon: "user"
            title: modelData.title; subtitle: modelData.as; image: modelData.image
            onActivated: {}
        }
    }
}
