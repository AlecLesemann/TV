import QtQuick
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
        onNameChanged: service.setOverlay(name)
        onProfilesRequested: { hide(); root.profilesRequested() }
    }
    NoticeWindow { id: notices; suppressVolume: overlay.name === "quick-settings" }
    ScreensaverWindow { id: saver }
    Veil { }
    FamilyGuard { }

    Connections {
        target: Tv
        function onToast(message, icon) { notices.toast(message, icon, 4500) }
        function onVolumeTouched() { notices.showVolume() }
        function onForegroundChanged() { overlay.hide() }
        function onIdleChanged() { if (Tv.idle) { overlay.hide(); saver.start() } else if (!saver._blank) saver.dismiss() }
    }
}
