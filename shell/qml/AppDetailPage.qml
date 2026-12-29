import QtQuick
import TV.UI

FocusScope {
    id: root
    property AppFlow flow
    property string appId
    property var _last: ({name: ""})
    readonly property var app: Tv.app(appId) || _last
    readonly property color tint: app.color || Theme.colorFor(app.name || "")
    readonly property string backdropImage: ""
    readonly property real dimming: 0
    readonly property var working: Tv.progress[appId]
    Component.onCompleted: _last = app

    readonly property var facts: {
        const out = []
        if (app.subscription && !(app.limitations || []).some(l => /subscription/i.test(l))) out.push({icon: "credit-card", text: "Needs your own subscription"})
        if (app.drm === "widevine") out.push({icon: "lock-key", text: "Plays protected video through Google Chrome"})
        for (const l of app.limitations || []) out.push({icon: "info", text: l})
        return out
    }

    Row {
        x: Theme.marginX
        y: 210
        spacing: 80
        AppTile { width: 560; showName: false; enabled: false; opacity: 1; app: Object.assign({}, root.app, {state: "", installed: true}) }
        Column {
            width: root.width - 2 * Theme.marginX - 640
            spacing: 24
            TvText { text: root.app.name; kind: "display"; width: parent.width }
            TvText { text: root.app.description || ""; width: parent.width; wrapMode: Text.WordWrap; maximumLineCount: 4; muted: true; font.weight: Font.Medium; lineHeight: 1.25 }
            Column {
                width: parent.width
                spacing: 12
                Repeater {
                    model: root.facts
                    Row {
                        required property var modelData
                        spacing: 18
                        width: (parent ? parent.width : 0)
                        Icon { name: modelData.icon; size: 32; color: Theme.accent; y: 4 }
                        TvText { text: modelData.text; kind: "caption"; muted: true; width: parent.width - 50; wrapMode: Text.WordWrap }
                    }
                }
            }
            Item { width: 1; height: 8 }
            Item {
                width: 520
                height: 72
                visible: root.working !== undefined
                ProgressLine { width: parent.width; anchors.verticalCenter: parent.verticalCenter; value: root.working || 0 }
            }
            Row {
                id: buttons
                spacing: 20
                function step(from, d) {
                    for (let i = from + d; i >= 0 && i < children.length; i += d)
                        if (children[i].visible && children[i].enabled) { children[i].forceActiveFocus(); return }
                }
                TvButton {
                    id: main
                    focus: true
                    primary: true
                    busy: root.working !== undefined
                    text: busy ? "Working" : root.app.installed ? "Open" : "Install"
                    icon: root.app.installed ? "play" : "download-simple"
                    onActivated: if (!busy) root.app.installed ? Tv.open(root.appId) : root.flow.install(root.app)
                    Keys.onRightPressed: buttons.step(0, 1)
                }
                TvButton {
                    text: "Update"
                    icon: "arrow-clockwise"
                    visible: root.app.installed === true && root.app.update_available === true && root.working === undefined
                    onActivated: { main.forceActiveFocus(); Tv.update(root.appId) }
                    Keys.onLeftPressed: buttons.step(1, -1)
                    Keys.onRightPressed: buttons.step(1, 1)
                }
                TvButton {
                    text: "Remove"
                    icon: "trash"
                    danger: true
                    visible: root.app.installed === true && root.app.removable !== false && root.working === undefined
                    onVisibleChanged: if (!visible && activeFocus) main.forceActiveFocus()
                    onActivated: root.flow.remove(root.app)
                    Keys.onLeftPressed: buttons.step(2, -1)
                }
            }
        }
    }
}
