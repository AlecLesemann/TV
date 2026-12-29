import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

SettingsPage {
    id: page
    title: "Parental controls"
    Component { id: editor; ProfileEditor {} }
    function lock(key, on) {
        // The service refuses this for a child until a grown-up's PIN was entered.
        App.askAdult(() => Settings.set(key, on, e => { if (e) App.report(null, e) }))
    }
    Heading { note: true; text: App.canLock ? "" : "Set a PIN on a grown-up's profile first. These locks ask for it." }
    Line {
        visible: !App.canLock && App.profile !== null
        icon: "lock-key"
        title: "Set a PIN for " + (App.profile ? App.profile.name : "")
        onActivated: App.stack.push(editor, {profileId: App.activeId})
    }
    Line {
        icon: "gear"
        kind: "toggle"
        enabled: App.canLock
        title: "Ask for a PIN to open Settings"
        checked: Settings.values["parental.require_pin_for_settings"] === true
        onToggled: next => page.lock("parental.require_pin_for_settings", next)
    }
    Line {
        icon: "download-simple"
        kind: "toggle"
        enabled: App.canLock
        title: "Ask for a PIN to install apps"
        checked: Settings.values["parental.require_pin_for_install"] === true
        onToggled: next => page.lock("parental.require_pin_for_install", next)
    }
    Heading { text: "Limits for each profile" }
    Repeater {
        model: App.profiles
        Line {
            id: line
            required property var modelData
            icon: " "
            title: modelData.name
            value: [modelData.kids ? "Kids" : "", modelData.allowed_apps ? modelData.allowed_apps.length + " apps" : "", modelData.max_rating || ""].filter(x => x).join("  ·  ") || "No limits"
            onActivated: App.stack.push(editor, {profileId: modelData.id})
            Avatar { x: 20; anchors.verticalCenter: parent.verticalCenter; size: 54; profile: line.modelData }
        }
    }
    Heading { note: true; text: "Netflix, YouTube and other services have their own parental controls inside the app." }
}
