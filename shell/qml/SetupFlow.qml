import QtQuick
import TV.System
import TV.UI

// First start, remote only: welcome, network when it is missing, name, browser, done.
Modal {
    id: root
    dismissable: false
    scrim: "transparent"
    property string step: "welcome"
    readonly property var steps: ["welcome", "network", "name", "browser", "done"]
    readonly property var browser: Tv.apps.find(a => a.kind === "runtime") || null
    property string trying: ""

    function next() {
        let i = steps.indexOf(step) + 1
        if (steps[i] === "network" && Tv.network.state === "online") i++
        if (steps[i] === "browser" && (!browser || browser.installed || Tv.network.state !== "online")) i++
        step = steps[Math.min(i, steps.length - 1)]
        if (step === "network") Tv.scanWifi()
    }
    onStepChanged: Qt.callLater(() => page.item && page.item.forceActiveFocus())
    Keys.onPressed: event => {
        event.accepted = true
        if (event.key === Qt.Key_Back && !event.isAutoRepeat && step !== "welcome") step = step === "browser" ? "name" : "welcome"
    }
    Rectangle { anchors.fill: parent; anchors.margins: -400; color: Theme.bg }
    Backdrop { anchors.fill: parent; anchors.margins: -200; tint: ({welcome: "#7a4524", network: "#24407a", name: "#5a2f6e", browser: "#1f5a5e", done: "#7a4524"})[root.step] }
    Loader {
        id: page
        anchors.fill: parent
        focus: true
        sourceComponent: ({welcome: welcome, network: network, name: name, browser: terms, done: done})[root.step]
        onLoaded: item.forceActiveFocus()
    }
    component Page: FocusScope {
        id: p
        property string title
        property string text
        property string action
        property string second
        signal activated()
        signal secondary()
        default property alias extra: extra.data
        Column {
            x: Theme.marginX * 1.5
            anchors.verticalCenter: parent.verticalCenter
            width: 1060
            spacing: 32
            TvText { text: p.title; kind: "display"; width: parent.width; wrapMode: Text.WordWrap; maximumLineCount: 3 }
            TvText { text: p.text; muted: true; width: 900; wrapMode: Text.WordWrap; maximumLineCount: 6; lineHeight: 1.3; font.weight: Font.Medium }
            Item { id: extra; width: parent.width; height: childrenRect.height }
            Row {
                spacing: 20
                TvButton { id: a; focus: true; primary: true; text: p.action; visible: text !== ""; onActivated: p.activated(); KeyNavigation.right: b.visible ? b : null }
                TvButton { id: b; text: p.second; visible: text !== ""; onActivated: p.secondary() }
            }
        }
    }
    Component {
        id: welcome
        Page {
            title: "Welcome to your TV"
            text: "Use the arrows and OK on your remote. Back goes back, and Home always brings you home."
            action: "Get started"
            onActivated: root.next()
        }
    }
    Component {
        id: network
        FocusScope {
            TvText { x: Theme.marginX; y: 110; text: "Connect to the internet"; kind: "title" }
            TvText { x: Theme.marginX; y: 190; text: Tv.network.state === "online" ? "Connected to " + Tv.networkText : root.trying ? "Connecting to " + root.trying : "Plug in a network cable, or choose your Wi-Fi."; muted: true }
            ListView {
                id: list
                x: Theme.marginX - 28
                y: 270
                width: 960
                height: 620
                clip: true
                focus: count > 0
                model: Tv.networks
                keyNavigationEnabled: true
                boundsBehavior: Flickable.StopAtBounds
                highlightMoveDuration: Theme.fast
                KeyNavigation.down: skip
                delegate: SettingRow {
                    required property int index
                    required property var modelData
                    width: list.width
                    icon: modelData.strength > 66 ? "wifi-high" : modelData.strength > 33 ? "wifi-medium" : "wifi-low"
                    title: modelData.ssid
                    value: modelData.active ? "Connected" : modelData.secure ? "Password" : "Open"
                    busy: root.trying === modelData.ssid
                    onActiveFocusChanged: if (activeFocus) list.currentIndex = index
                    onActivated: {
                        if (modelData.active) root.next()
                        else if (modelData.secure && !modelData.saved) { password.ssid = modelData.ssid; password.edit("Password for " + modelData.ssid, "", {password: true, minLength: 8, done: "Connect"}) }
                        else root.join(modelData.ssid, "")
                    }
                }
            }
            Row {
                x: Theme.marginX
                y: 930
                spacing: 20
                TvButton { id: skip; focus: list.count === 0; text: Tv.network.state === "online" ? "Continue" : "Skip for now"; primary: Tv.network.state === "online"; onActivated: root.next(); KeyNavigation.up: list; KeyNavigation.right: again }
                TvButton { id: again; text: "Search again"; icon: "arrow-clockwise"; onActivated: Tv.scanWifi(); KeyNavigation.up: list }
            }
        }
    }
    function join(ssid, secret) {
        trying = ssid
        Tv.connectWifi(ssid, secret, e => { if (e) failed(ssid, e.message) })
    }
    function failed(ssid, reason) { trying = ""; problem.ask("Couldn't connect to " + ssid, reason || "Check the password and try again.", ["OK"]) }
    Connections {
        target: Tv
        function onWifiFailed(ssid, reason) { root.failed(ssid, reason) }
        function onNetworkChanged() { if (Tv.network.state === "online" && root.step === "network" && root.trying) { root.trying = ""; root.next() } }
    }
    Component {
        id: name
        Page {
            title: "What should the TV call you?"
            text: Tv.profile ? "Your profile is named " + Tv.profile.name + ". It keeps your history, settings and sign-ins apart from everyone else's. You can add more people later." : ""
            action: "Continue"
            second: "Change name"
            onActivated: root.next()
            onSecondary: naming.edit("Your name", Tv.profile ? Tv.profile.name : "", {minLength: 1, maxLength: 24, capitalise: true})
        }
    }
    Component {
        id: terms
        Page {
            title: "Streaming needs " + root.browser.name
            text: "Netflix, YouTube and other services run in " + root.browser.name + ", which is downloaded from its maker. By continuing you accept the "
                  + ((root.browser.terms || {}).name || "maker's terms") + ((root.browser.terms || {}).url ? ". Read them on your phone or computer at " + root.browser.terms.url : "") + "."
            action: "Accept and download"
            second: "Not now"
            onActivated: { Tv.install(root.browser.id); root.next() }
            onSecondary: root.next()
        }
    }
    Component {
        id: done
        Page {
            title: "You're all set"
            text: "Hold Home for quick settings. Press Menu on an app to move or remove it."
            action: "Start watching"
            onActivated: Settings.set("system.setup_complete", true)
        }
    }
    TextEntry { id: password; property string ssid; onAccepted: text => root.join(ssid, text) }
    TextEntry { id: naming; onAccepted: text => { if (Tv.profile) Tv.updateProfile(Tv.profile.id, {name: text.trim()}, e => { if (e) problem.ask("Couldn't save the name", e.message, ["OK"]) }) } }
    Dialog { id: problem }
}
