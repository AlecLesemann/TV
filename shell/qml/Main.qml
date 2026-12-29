import QtQuick
import TV.System
import TV.UI

TvWindow {
    id: window
    title: "TV"
    readonly property bool setupNeeded: Settings.available && Settings.values["system.setup_complete"] === false
    property bool started: false

    Backdrop {
        id: backdrop
        anchors.fill: parent
        anchors.margins: -200
        tint: stack.current && stack.current.page && stack.current.page.tint || "#24407a"
        image: stack.current && stack.current.page && stack.current.page.backdropImage || ""
        dimming: stack.current && stack.current.page && stack.current.page.dimming || 0
    }
    PageStack {
        id: stack
        anchors.fill: parent
        focus: true
        initial: Component { HomePage { flow: appFlow; onNavigate: (page, p) => window.go(page, p) } }
    }
    Component { id: appsPage; AppsPage { flow: appFlow; onNavigate: (page, p) => window.go(page, p) } }
    Component { id: detailPage; AppDetailPage { flow: appFlow } }

    AppFlow { id: appFlow; onDetails: app => window.go("app", {appId: app.id}) }
    LaunchScreen { id: launchScreen }
    Loader {
        id: picker
        anchors.fill: parent
        z: 1200
        active: false
        sourceComponent: ProfilePicker { onDone: { picker.active = false; stack.forceActiveFocus() } }
        onLoaded: { item.open() }
    }
    Loader {
        anchors.fill: parent
        z: 1300
        active: window.setupNeeded
        sourceComponent: SetupFlow { }
        onLoaded: item.open()
        onActiveChanged: if (!active) stack.forceActiveFocus()
    }

    function go(page, properties) {
        if (page === "apps") stack.push(appsPage, properties)
        else if (page === "app") stack.push(detailPage, properties)
    }

    Shell { id: shell; onProfilesRequested: { Tv.goHome(); picker.active = true } }

    Connections {
        target: Tv
        function onProfilesChanged() {
            if (window.started || Tv.profiles.length === 0) return
            window.started = true
            if (shell.service.firstStart() && !window.setupNeeded && (Tv.profiles.length > 1 || (Tv.profile && Tv.profile.has_pin)))
                picker.active = true
        }
        function onOpenRequested(app, options) { Tv.goHome(); appFlow.begin(app, options) }
        function onLaunchFailed(name, reason) { appFlow.problem(name, reason) }
        function onProfileSwitched() { stack.popToFirst() }
    }
}
