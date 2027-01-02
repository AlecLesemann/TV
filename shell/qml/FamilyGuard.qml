import QtQuick
import org.kde.layershell as LayerShell
import TV.System
import TV.UI

// Keeps a child's profile to its time per day and its bedtime (Settings > Parental controls). When time is up it closes
// what is playing and covers the TV until a grown-up's PIN, another profile or sleep.
//   family.limits  [[profile id, minutes a day or 0, bedtime hour or -1, hour it ends], ...]
//   family.used    [[profile id, "yyyy-mm-dd", minutes], ...]
Item {
    id: root
    readonly property string who: Tv.profile && Tv.profile.kids ? Tv.profile.id : ""
    readonly property var rule: who && Settings.loaded ? (Settings.values["family.limits"] || []).find(l => l[0] === who) || null : null
    readonly property string today: Qt.formatDate(Clock.now, "yyyy-MM-dd")
    readonly property int used: { const u = (Settings.values["family.used"] || []).find(u => u[0] === who && u[1] === today); return u ? u[2] : 0 }
    readonly property int remaining: rule && rule[1] > 0 ? rule[1] - used : 1440
    property double upUntil: 0                 // a grown-up let the child stay up until then
    readonly property bool late: !!rule && rule[2] >= 0 && Theme.within(Clock.hour, rule[2], rule[3]) && Clock.now.getTime() >= upUntil
    readonly property bool locked: !!rule && (remaining <= 0 || late)
    onWhoChanged: upUntil = 0
    onLockedChanged: if (locked) stop()
    function stop() { if (Tv.foreground !== "") Tv.closeApp(Tv.foreground); for (const a of Tv.running) if (a.id !== Tv.foreground) Tv.closeApp(a.id); Tv.goHome() }
    function spend(minutes) {
        const others = (Settings.values["family.used"] || []).filter(u => u[1] === today && u[0] !== who)
        Settings.set("family.used", others.concat([[who, today, used + minutes]]))
    }
    function allowMore() {
        if (remaining <= 0) spend(Math.min(0, remaining - 30))
        if (rule[2] >= 0) upUntil = Clock.now.getTime() + 30 * 60000
    }
    Timer {
        // Only what is watched counts, not the home screen or a screensaver.
        interval: 60000; repeat: true
        running: !!root.rule && !root.locked && Tv.foreground !== "" && !Tv.idle
        onTriggered: {
            if (root.rule[1] > 0) { root.spend(1); if (root.remaining === 5) Tv.toast("5 minutes left for today", "hourglass-medium") }
            if (root.rule[2] >= 0 && Clock.minute === 55 && Theme.within((Clock.hour + 1) % 24, root.rule[2], root.rule[3]) && !Theme.within(Clock.hour, root.rule[2], root.rule[3])) Tv.toast("Bedtime in 5 minutes", "moon")
        }
    }
    Connections { target: Tv; enabled: root.locked; function onForegroundChanged() { if (Tv.foreground !== "") root.stop() } }

    Loader {
        active: root.locked
        sourceComponent: TvWindow {
            title: "Time is up"
            LayerShell.Window.scope: "tvos-family"
            LayerShell.Window.layer: LayerShell.Window.LayerOverlay
            LayerShell.Window.anchors: LayerShell.Window.AnchorTop | LayerShell.Window.AnchorBottom | LayerShell.Window.AnchorLeft | LayerShell.Window.AnchorRight
            LayerShell.Window.exclusionZone: -1
            LayerShell.Window.keyboardInteractivity: LayerShell.Window.KeyboardInteractivityExclusive
            Backdrop { anchors.fill: parent; tint: "#2d3f8f" }
            FocusScope {
                anchors.fill: parent
                focus: true
                Column {
                    anchors.centerIn: parent
                    spacing: 36
                    Icon { anchors.horizontalCenter: parent.horizontalCenter; name: root.late ? "moon-stars" : "hourglass-low"; size: 150; filled: true; color: Theme.accent }
                    TvText { anchors.horizontalCenter: parent.horizontalCenter; text: root.late ? "It’s bedtime" : "That’s all for today"; kind: "display" }
                    TvText { anchors.horizontalCenter: parent.horizontalCenter; text: root.late ? "The TV is back at " + Clock.format(new Date(2000, 0, 1, root.rule ? root.rule[3] : 7)) + "." : "There is new TV time tomorrow."; muted: true; visible: !root.late }
                    Item { width: 1; height: 12 }
                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 24
                        TvButton { id: more; focus: true; icon: "lock-key-open"; text: "30 more minutes"; KeyNavigation.right: other
                                   onActivated: if (Tv.guardian) pin.ask("Enter " + Tv.guardian.name + "'s PIN"); else root.allowMore() }
                        TvButton { id: other; icon: "users"; text: "Switch profile"; KeyNavigation.right: rest; onActivated: people.active = true }
                        TvButton { id: rest; icon: "moon"; text: "Sleep"; onActivated: Tv.sleep() }
                    }
                }
                PinEntry {
                    id: pin
                    onEntered: value => Tv.checkPin(Tv.guardian.id, value, (ok, error) => {
                        if (error) fail(error.message || "Try again in a moment")
                        else if (!ok) fail("That PIN isn't right")
                        else { succeed(); root.allowMore() }
                    })
                }
                Loader { id: people; anchors.fill: parent; active: false; sourceComponent: ProfilePicker { onDone: { people.active = false; more.forceActiveFocus() } } onLoaded: item.open() }
            }
        }
    }
}
