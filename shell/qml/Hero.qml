import QtQuick
import TV.System
import TV.UI

// Featured area. What it shows is always real: something half watched, something from the library, or an app.
FocusScope {
    id: root
    property AppFlow flow
    signal details(string id)
    signal browse()
    property int index: 0
    property bool paused: false             // scrolled away
    readonly property var features: build(Tv.continueWatching, Tv.suggested, Tv.installed, Tv.available)
    readonly property var feature: features[Math.min(index, features.length - 1)]

    function build(watching, library, installed, available) {
        const out = []
        for (const m of watching.slice(0, 1))
            out.push({eyebrow: "Continue watching", title: m.title, media: m, tint: Theme.colorFor(m.title), backdrop: m.backdrop || "",
                      text: [m.subtitle, m.duration_ms ? Clock.duration(m.duration_ms - (m.position_ms || 0)) + " left" : ""].filter(x => x).join("  ·  "),
                      action: "Resume", icon: "play", more: m.overview || ""})
        for (const m of library.filter(m => m.backdrop).slice(0, 2))
            out.push({eyebrow: "From your library", title: m.title, media: m, tint: Theme.colorFor(m.title), backdrop: m.backdrop,
                      text: [m.subtitle, m.duration_ms ? Clock.duration(m.duration_ms) : ""].filter(x => x).join("  ·  "), action: "Play", icon: "play", more: m.overview || ""})
        const spot = installed.filter(a => a.category === "video" || a.category === "music").slice(0, 3)
        for (const a of spot)
            out.push({eyebrow: a.category === "music" ? "Music" : "Streaming", title: a.name, app: a, tint: a.color || Theme.colorFor(a.name), backdrop: "",
                      text: a.description || "", action: "Open", icon: "play"})
        if (out.length < 3)
            for (const a of available.slice(0, 3 - out.length))
                out.push({eyebrow: "Get the app", title: a.name, app: a, tint: a.color || Theme.colorFor(a.name), backdrop: "",
                          text: a.description || "", action: "Install", icon: "download-simple"})
        if (!out.length)
            out.push({eyebrow: Clock.date, title: Tv.profile ? "Hello, " + Tv.profile.name : "Welcome", tint: Theme.glow, backdrop: "",
                      text: "Your apps and media appear here.", action: "Browse apps", icon: "squares-four"})
        return out
    }
    function focusFirst() { primary.forceActiveFocus() }
    function go(step) { index = (index + step + features.length) % features.length; rotate.restart() }
    onFeaturesChanged: if (index >= features.length) index = 0

    Timer {
        id: rotate
        interval: 12000
        running: root.features.length > 1 && Tv.foreground === "" && !Theme.reduceMotion && !Tv.idle && !paused
        repeat: true
        onTriggered: root.index = (root.index + 1) % root.features.length
    }
    Keys.onPressed: event => { rotate.restart(); event.accepted = false }

    Column {
        id: words
        x: Theme.marginX
        anchors { bottom: parent.bottom; bottomMargin: 56 }
        width: 1060
        spacing: 18
        TvText { text: root.feature.eyebrow; muted: true }
        TvText {
            width: parent.width
            text: root.feature.title
            kind: "display"
            wrapMode: Text.WordWrap
            maximumLineCount: 2
        }
        TvText {
            width: 860
            text: root.feature.text
            visible: text !== ""
            font.weight: Font.Medium
            muted: true
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            lineHeight: 1.25
        }
        TvText {
            width: 860
            text: root.feature.more || ""
            visible: text !== ""
            kind: "caption"
            muted: true
            wrapMode: Text.WordWrap
            maximumLineCount: root.feature.title.length > 26 ? 1 : 2
        }
        Item { width: 1; height: 6 }
        Row {
            spacing: 20
            TvButton {
                id: primary
                focus: true
                primary: true
                text: root.feature.action
                icon: root.feature.icon
                KeyNavigation.right: more.visible ? more : null
                Keys.onRightPressed: event => { if (more.visible) event.accepted = false; else root.go(1) }
                Keys.onLeftPressed: root.go(-1)
                onActivated: {
                    const f = root.feature
                    if (f.media) Tv.openMedia(f.media)
                    else if (f.app) Tv.open(f.app.id)
                    else root.browse()
                }
            }
            TvButton {
                id: more
                visible: root.feature.app !== undefined
                text: "Details"
                KeyNavigation.left: primary
                Keys.onRightPressed: root.go(1)
                onActivated: root.details(root.feature.app.id)
                onVisibleChanged: if (!visible && activeFocus) primary.forceActiveFocus()
            }
        }
        // Keep one feature's words from popping into the next.
        opacity: 1
        SequentialAnimation {
            id: change
            NumberAnimation { target: words; property: "opacity"; from: 0; to: 1; duration: Theme.normal * 1.5 }
        }
        Connections { target: root; function onIndexChanged() { change.restart() } }
    }
    Row {
        anchors { right: parent.right; rightMargin: Theme.marginX; bottom: parent.bottom; bottomMargin: 80 }
        spacing: 12
        visible: root.features.length > 1
        Repeater {
            model: root.features.length
            Rectangle {
                required property int index
                width: index === root.index ? 40 : 12
                height: 12
                radius: 6
                color: index === root.index ? Theme.text : Theme.track
                Behavior on width { NumberAnimation { duration: Theme.normal } }
            }
        }
    }
}
