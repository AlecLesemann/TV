import QtQuick
import TV.System
import TV.UI
import "logic.js" as Logic

TvWindow {
    id: root
    title: "Tools"
    readonly property var tools: [
        ["alarms", "Alarms", "alarm"], ["timers", "Timers", "timer"], ["stopwatch", "Stopwatch", "clock-countdown"], ["reminders", "Reminders", "bell"], ["lists", "Lists", "list-checks"], ["calendar", "Calendar", "calendar-dots"],
        ["calculator", "Calculator", "calculator"], ["tip", "Tip and split", "receipt"], ["units", "Units", "ruler"], ["currency", "Currencies", "currency-circle-dollar"], ["clocks", "World clock", "globe-hemisphere-west"], ["sky", "Sun and moon", "sun-horizon"],
        ["radio", "Radio", "radio"], ["sounds", "Sleep sounds", "cloud-rain"], ["breathing", "Breathing", "wind"], ["workout", "Workout", "barbell"], ["news", "News", "newspaper"], ["dictionary", "Dictionary", "book-open-text"],
        ["dice", "Dice and coin", "dice-five"], ["wheel", "Picker wheel", "chart-pie-slice"], ["scores", "Scoreboard", "trophy"], ["wifi", "Guest Wi-Fi", "qr-code"], ["screen", "Screen test", "television-simple"]
    ]
    readonly property var files: ({alarms: "AlarmsTool", timers: "TimersTool", stopwatch: "StopwatchTool", reminders: "RemindersTool", lists: "ListsTool", calendar: "CalendarTool", calculator: "CalculatorTool", tip: "TipTool",
        units: "UnitsTool", currency: "CurrencyTool", clocks: "ClocksTool", sky: "SkyTool", radio: "RadioTool", sounds: "SoundsTool", breathing: "BreathingTool", workout: "WorkoutTool", news: "NewsTool", dictionary: "DictionaryTool",
        dice: "DiceTool", wheel: "WheelTool", scores: "ScoresTool", wifi: "WifiTool", screen: "ScreenTool"})
    function open(id) {
        const file = files[id]
        if (!file) return
        const c = Qt.createComponent("TV.Tools", file)
        if (c.status === Component.Error) { console.warn(c.errorString()); return }
        stack.push(c)
    }
    function take(options) { if (options && options.tool) { stack.popToFirst(); open(options.tool) } }
    Component.onCompleted: {
        App.host = dialogs; App.stack = stack
        const at = Application.arguments.indexOf("--options")
        if (at > 0) try { take(JSON.parse(Application.arguments[at + 1])) } catch (e) {}
    }
    DBusService { service: "Apps1"; onSignalReceived: (name, args) => { if (name === "OptionsReceived" && args[0] === "tools") try { root.take(JSON.parse(args[1])) } catch (e) {} } }
    // What is running shows on the first page too.
    property double now: Date.now()
    readonly property var timer: Rings.of("timer")[0] || null
    readonly property var alarm: Rings.of("alarm").filter(r => r.on)[0] || null
    readonly property var reminder: Rings.of("reminder")[0] || null
    Timer { interval: 1000; repeat: true; running: root.timer !== null && stack.depth === 1; triggeredOnStart: true; onTriggered: root.now = Date.now() }
    function note(id) {
        return id === "timers" && timer ? Logic.span(timer.at - now) : id === "alarms" && alarm ? Clock.format(new Date(alarm.at)) : id === "reminders" && reminder ? App.day(reminder.at)
             : id === "radio" && App.playing ? App.playing : id === "sounds" && App.noise ? App.noise : ""
    }

    Backdrop { anchors.fill: parent; tint: Theme.glow }
    PageStack {
        id: stack
        anchors { fill: parent; leftMargin: Theme.marginX; rightMargin: Theme.marginX; topMargin: Theme.marginY; bottomMargin: 24 }
        focus: true
        onExitRequested: root.exit()
        initial: Component {
            FocusScope {
                TvText { id: head; text: "Tools"; kind: "title" }
                GridView {
                    id: grid
                    anchors { fill: parent; topMargin: head.height + 28; leftMargin: -12; rightMargin: -12 }
                    focus: true
                    cellWidth: width / 6
                    cellHeight: 212
                    model: root.tools
                    boundsBehavior: Flickable.StopAtBounds
                    delegate: Focusable {
                        id: tile
                        required property int index
                        required property var modelData
                        readonly property string note: root.note(modelData[0])
                        width: grid.cellWidth; height: grid.cellHeight
                        Accessible.name: modelData[1]
                        onActiveFocusChanged: if (activeFocus) grid.currentIndex = index
                        onActivated: root.open(modelData[0])
                        Rectangle { anchors { fill: parent; margins: 12 } radius: Theme.radius; color: Theme.surface; border { width: Theme.highContrast ? 2 : 0; color: Theme.line } }
                        FocusFill { anchors { fill: parent; margins: 12 } shown: tile.focused; radius: Theme.radius }
                        Column {
                            anchors.centerIn: parent
                            spacing: tile.note ? 4 : 14
                            Icon { anchors.horizontalCenter: parent.horizontalCenter; name: tile.modelData[2]; size: tile.note ? 52 : 64; filled: tile.focused; color: tile.focused ? Theme.focusText : Theme.accent }
                            TvText { anchors.horizontalCenter: parent.horizontalCenter; text: tile.modelData[1]; color: tile.focused ? Theme.focusText : Theme.text }
                            TvText { anchors.horizontalCenter: parent.horizontalCenter; visible: tile.note !== ""; width: Math.min(implicitWidth, tile.width - 48); text: tile.note; kind: "caption"; color: tile.focused ? Theme.focusTextMuted : Theme.textMuted }
                        }
                    }
                }
            }
        }
    }
    // These go on while another tool, or another app, is open.
    SoundPlayer { id: sound; onFailed: { App.playing = ""; App.noise = ""; App.stationFailed() } }
    Connections {
        target: App
        function onPlay(kind, name, what) {
            App.playing = kind === "station" ? name : ""; App.noise = kind === "noise" ? name : ""
            if (kind === "station") sound.station(what); else if (kind === "noise") sound.noise(what); else sound.stop()
        }
    }

    Item {
        id: dialogs
        anchors.fill: parent
        property var onChoice: null
        property var onText: null
        property var onTime: null
        function choose(title, options, current, callback, message) { onChoice = callback; dialog.choose(title, options, current, message) }
        function ask(title, message, options, callback) { onChoice = callback || null; dialog.ask(title, message, options) }
        function edit(title, value, options, callback) { onText = callback; entry.edit(title, value, options) }
        function pickTime(title, h, m, length, callback) { onTime = callback; picker.pick(title, h, m, length) }
        Dialog {
            id: dialog
            onChosen: (index, option) => { const f = dialogs.onChoice; dialogs.onChoice = null; if (f) f(index, option) }
            onDismissed: { const f = dialogs.onChoice; dialogs.onChoice = null; if (f) f(-1, null) }
        }
        TextEntry { id: entry; onAccepted: text => { const f = dialogs.onText; if (f) f(text) } }
        TimePicker { id: picker; onAccepted: (h, m) => { const f = dialogs.onTime; if (f) f(h, m) } }
    }
}
