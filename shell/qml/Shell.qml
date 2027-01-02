import QtQuick
import TV.System
import TV.UI

// Overlay windows and the Shell1 service that controls them.
Item {
    id: root
    property alias service: service
    signal profilesRequested()

    function show(name) {
        if (saver.showing) { saver.dismiss(); return }
        if (name === "picture-off") { hide(); saver.blank(); return }
        if (name === "screensaver") { hide(); saver.preview(); return }
        if (service.Overlay === name) { hide(); return }
        if (name === "profiles") { hide(); root.profilesRequested(); return }
        overlay.show(name)
    }
    function hide() { overlay.hide() }

    ShellService {
        id: service
        onShowRequested: name => root.show(name)
        onHideRequested: root.hide()
        onToastRequested: (message, options) => notices.toast(message, options.icon || "info", options.timeout_ms || 4000)
    }
    OverlayWindow {
        id: overlay
        onPictureOff: saver.blank()
        onScreenshot: shutter.restart()
        onNameChanged: service.setOverlay(name)
        onProfilesRequested: { hide(); root.profilesRequested() }
    }
    NoticeWindow { id: notices; suppressVolume: overlay.name === "quick-settings" }
    ScreensaverWindow { id: saver }
    // After the quick settings have faded out.
    Timer { id: shutter; interval: Theme.normal + 250; onTriggered: service.screenshot() }
    Connections {
        target: service
        function onScreenshotTaken(ok) { notices.toast(ok ? "Saved with your photos" : "The screenshot didn't work", ok ? "camera" : "warning", 3500); if (ok) media.call("Scan", ["local"]) }
    }
    DBusService { id: media; service: "Media1" }
    Veil { }
    // Once after every update. A TV that is being set up has nothing to compare with.
    DBusService {
        id: system
        property string version
        service: "System1"
        onAvailableChanged: if (available) json("Info", [], (i, e) => { if (!e && i.version) { version = i.version; root.compare() } })
    }
    Connections { target: Settings; function onLoadedChanged() { root.compare() } }
    function compare() {
        if (!Settings.loaded || !system.version || Settings.values["system.seen_version"] === system.version) return
        Settings.set("system.seen_version", system.version)
        if (Settings.values["system.setup_complete"] && !Tv.foreground) overlay.show("whats-new")
    }
    FamilyGuard { }
    RingWindow { onRinging: { overlay.hide(); saver.dismiss(); if (Tv.idle) Tv.powerService.call("Wake", []) } }

    Connections {
        target: Tv
        function onToast(message, icon) { notices.toast(message, icon, 4500) }
        function onVolumeTouched() { notices.showVolume() }
        function onForegroundChanged() { overlay.hide() }
        function onIdleChanged() { if (Tv.idle) { overlay.hide(); saver.start() } else if (!saver._blank) saver.dismiss() }
    }
}
