import QtQuick
import TV.UI

FocusScope {
    id: root
    required property var app
    readonly property var me: Titles.me
    Backdrop { anchors.fill: parent; tint: root.me.tint; dimming: 0.5 }
    TvText { x: Theme.marginX; y: Theme.marginY + 20; kind: "title"; text: root.me.name }
    FocusScope {
        x: Theme.marginX; y: 180
        width: 1300; height: list.height
        focus: true
        TvList {
            id: list
            width: parent.width
            height: contentHeight
            focus: true
            spacing: 12
            model: [
                {icon: "arrow-square-out", title: "Open " + root.me.name + "'s own pages", text: "Sign in, choose your profile, and see your own list and where you left off. Only " + root.me.name + " itself knows these.", run: () => root.app.openSite(root.me.home)},
                {icon: "key", title: Titles.key ? "Remove the TMDB key" : "Add films", text: Titles.key ? "Films are then no longer listed in the four streaming apps." : "With a free key from themoviedb.org (Settings > API), films are listed here too, for all four streaming apps.", run: () => Titles.key ? sure.ask("Remove the TMDB key?", "", [{text: "Remove", danger: true, run: () => Titles.forgetKey()}, {text: "Cancel", run: () => {}}], 1) : root.app.askKey()},
                {icon: "trash", title: "Clear “Recently opened”", text: "Your history on " + root.me.name + " itself does not change.", run: () => Titles.forgetAll()}
            ]
            delegate: SettingRow {
                required property int index
                required property var modelData
                width: list.width
                icon: modelData.icon; title: modelData.title; description: modelData.text
                onActiveFocusChanged: if (activeFocus) list.currentIndex = index
                onActivated: modelData.run()
            }
        }
    }
    TvText {
        x: Theme.marginX + 16
        anchors { bottom: parent.bottom; bottomMargin: Theme.marginY }
        width: 1300
        kind: "caption"; dim: true; wrapMode: Text.WordWrap; lineHeight: 1.3
        text: "Series: TVmaze.com, licensed CC BY-SA. Titles can differ by country.\n" + (Titles.key ? "Films: this product uses the TMDB API but is not endorsed or certified by TMDB. Where to watch: JustWatch.\n" : "") + "This app is not made or endorsed by " + root.me.name + "."
    }
    Dialog { id: sure; parent: root.app.stage; onChosen: (i, o) => o.run() }
}
