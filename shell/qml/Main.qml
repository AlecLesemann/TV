import QtQuick
import TV.System
import TV.UI

TvWindow {
    id: window
    title: "TV"
    readonly property bool setupNeeded: Settings.loaded && Settings.values["system.setup_complete"] === false
    property bool started: false

    Loader {
        id: own
        anchors.fill: parent
        anchors.margins: window.inset < 1 ? -200 : 0
        active: (Settings.values["background.kind"] || "design") !== "design" && !Theme.highContrast
        sourceComponent: Background { dimming: backdrop.dimming }
    }
    Backdrop {
        id: backdrop
        artOnly: own.active
        anchors.fill: parent
        anchors.margins: -200
        tint: stack.current && stack.current.page && stack.current.page.tint || Theme.glow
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
    LaunchScreen { id: launchScreen; onFinished: stack.forceActiveFocus() }
    Loader {
        id: picker
        anchors.fill: parent
        z: 1200
        active: false
        sourceComponent: ProfilePicker { onDone: { picker.active = false; stack.forceActiveFocus(); window.openFirst() } }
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

    // Asks who is watching, once per session, when the profiles and settings have both arrived.
    function greet() {
        if (started || !Settings.loaded || Tv.profiles.length === 0) return
        started = true
        const fresh = shell.service.firstStart()
        starting = fresh
        if (fresh && !setupNeeded && (Tv.profiles.length > 1 || Tv.profiles[0].has_pin))
            picker.active = true
        else if (!setupNeeded) openFirst()
    }
    // The app this profile wants to see at once. Only right after the TV has started, and not after going home.
    property bool starting: true
    function openFirst() {
        const id = Settings.values["home.start_app"], a = id && Tv.app(id)
        if (!starting || id && Tv.apps.length === 0) return
        starting = false
        if (a && a.installed && Tv.foreground === "") Tv.open(id)
    }
    Connections { target: Tv; enabled: window.starting && window.started && !picker.active; function onAppsChanged() { window.openFirst() } }
    Connections { target: Settings; function onLoadedChanged() { window.greet() } }

    function go(page, properties) {
        if (page === "apps") stack.push(appsPage, properties)
        else if (page === "app") stack.push(detailPage, properties || {})
    }

    Shell { id: shell; onProfilesRequested: { Tv.goHome(); picker.active = true } }

    Connections {
        target: Tv
        function onProfilesChanged() { window.greet() }
        function onOpenRequested(app, options) { Tv.goHome(); appFlow.begin(app, options) }
        function onLaunchFailed(id, name, reason) { appFlow.problem(name, reason, id) }
        function onProfileSwitched() { stack.popToFirst() }
    }
}
