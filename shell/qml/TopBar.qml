import QtQuick
import TV.System
import TV.UI

// Profile and sections on the left; search, quick settings, network and time on the right.
FocusScope {
    id: root
    property string section: "home"
    signal navigate(string page)
    signal overlay(string name)
    implicitHeight: 76

    component Tab: Focusable {
        id: tab
        property string text
        property bool selected: false
        width: label.implicitWidth + 52
        height: 64
        Accessible.name: text
        Rectangle {
            anchors.fill: parent
            radius: Theme.pill(height)
            border.width: tab.focused ? Theme.focusBorder : 0
            border.color: Theme.ringColor
            color: tab.focused ? Theme.focusFill : tab.selected ? Theme.surfaceStrong : "transparent"
            Behavior on color { ColorAnimation { duration: Theme.fast } }
        }
        TvText {
            id: label
            anchors.centerIn: parent
            text: tab.text
            color: tab.focused ? Theme.focusText : tab.selected ? Theme.text : Theme.textMuted
        }
    }
    component Round: Focusable {
        id: round
        property string icon
        property string label
        width: 64
        height: 64
        Accessible.name: label
        Rectangle { anchors.fill: parent; radius: Theme.pill(64); color: round.focused ? Theme.focusFill : "transparent"; border.width: round.focused ? Theme.focusBorder : 0; border.color: Theme.ringColor }
        Icon { anchors.centerIn: parent; name: round.icon; size: 36; color: round.focused ? Theme.focusText : Theme.text }
    }

    Row {
        id: left
        x: Theme.marginX
        anchors.verticalCenter: parent.verticalCenter
        spacing: 14
        Focusable {
            id: who
            width: 64; height: 64
            onActivated: root.overlay("profiles")
            KeyNavigation.right: home
            Accessible.name: "Profile, " + (Tv.profile ? Tv.profile.name : "")
            Avatar { size: 64; profile: Tv.profile; scale: who.focused ? 1.06 : 1 }
            FocusRing { shown: who.focused; radius: 32 }
        }
        Item { width: 10; height: 1 }
        Tab { id: home; focus: true; text: "Home"; selected: root.section === "home"; KeyNavigation.right: apps; onActivated: root.navigate("home") }
        Tab { id: apps; text: "Apps"; selected: root.section === "apps"; KeyNavigation.right: library.visible ? library : search; onActivated: root.navigate("apps") }
        Tab { id: library; text: (Tv.app("media") || {}).name || ""; visible: Tv.app("media") !== null; KeyNavigation.right: search; onActivated: Tv.open("media") }
    }
    Row {
        anchors { right: parent.right; rightMargin: Theme.marginX; verticalCenter: parent.verticalCenter }
        spacing: 10
        Row {
            visible: Tv.downloadText !== ""
            anchors.verticalCenter: parent.verticalCenter
            spacing: 12
            rightPadding: 14
            Icon { name: "download-simple"; size: 30; color: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
            TvText { text: Tv.downloadText; muted: true; anchors.verticalCenter: parent.verticalCenter }
        }
        Round { id: search; icon: "magnifying-glass"; label: "Search"; KeyNavigation.left: library.visible ? library : apps; KeyNavigation.right: quick; onActivated: root.overlay("search") }
        Round { id: quick; icon: "sliders-horizontal"; label: "Quick settings"; KeyNavigation.right: surprise.visible ? surprise : sky.visible ? sky : null; onActivated: root.overlay("quick-settings") }
        Round { id: surprise; visible: Settings.values["home.surprise"] === true && Tv.suggested.length > 1; icon: "shuffle"; label: "Surprise me"; KeyNavigation.right: sky.visible ? sky : null
                onActivated: { const all = Tv.suggested.filter(i => i.kind !== "photo"); if (all.length) Tv.openMedia(all[Math.floor(Math.random() * all.length)]) } }
        Item { width: 14; height: 1 }
        Icon {
            name: Tv.networkIcon
            size: 34
            color: Tv.network.state === "online" ? Theme.textMuted : Theme.accent
            anchors.verticalCenter: parent.verticalCenter
        }
        Item { width: 14; height: 1 }
        Focusable {
            id: sky
            visible: Settings.values["home.weather"] === true && Weather.now !== ""
            width: temperature.implicitWidth + 92
            height: 64
            Accessible.name: "Weather, " + Weather.now + " " + Weather.words
            onActivated: root.overlay("forecast")
            Rectangle { anchors.fill: parent; radius: Theme.pill(height); color: sky.focused ? Theme.focusFill : "transparent"; border.width: sky.focused ? Theme.focusBorder : 0; border.color: Theme.ringColor }
            Icon { x: 20; anchors.verticalCenter: parent.verticalCenter; name: Weather.icon; size: 36; color: sky.focused ? Theme.focusText : Theme.text }
            TvText { id: temperature; x: 68; anchors.verticalCenter: parent.verticalCenter; text: Weather.now; color: sky.focused ? Theme.focusText : Theme.text }
        }
        TvText { text: Clock.time; kind: "heading"; anchors.verticalCenter: parent.verticalCenter }
    }
}
