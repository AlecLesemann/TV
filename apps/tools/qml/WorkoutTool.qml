import QtQuick
import TV.System
import TV.UI
import "logic.js" as Logic

// Rounds of work and rest, with a sound at each change.
FocusScope {
    id: root
    property int work: 30
    property int rest: 15
    property int rounds: 8
    property int round: 0                  // 0: not started
    property string phase: ""              // ready, work, rest, done
    property double until: 0
    property double rests: 0               // ms that were left when it was paused; 0: not paused
    property double now: Date.now()
    readonly property int whole: rounds * (work + rest) - rest
    function enter(p, seconds) { phase = p; until = Date.now() + seconds * 1000; now = Date.now(); if (p !== "ready") bell.ring(p === "done" ? 3 : 1) }
    function start() { round = 1; rests = 0; enter("ready", 5); page.visible = false; running.forceActiveFocus() }
    function tick() {
        now = Date.now()
        if (now < until) return
        if (phase === "ready" || phase === "rest") { if (phase === "rest") round++; enter("work", work) }
        else if (phase === "work") { if (round >= rounds) enter("done", 0); else if (rest) enter("rest", rest); else { round++; enter("work", work) } }
    }
    function stop() { phase = ""; round = 0; page.visible = true; page.forceActiveFocus() }
    SoundPlayer { id: bell }
    Timer { interval: 100; repeat: true; running: root.phase !== "" && root.phase !== "done" && !root.rests; onTriggered: root.tick() }
    Item {
        id: running
        Keys.onPressed: event => {
            if (root.phase === "") return
            if (event.key === Qt.Key_Back) { event.accepted = true; if (!event.isAutoRepeat) root.stop() }
            else if (event.key === Qt.Key_Return && !event.isAutoRepeat) {
                event.accepted = true
                if (root.phase === "done") root.stop()
                else if (root.rests) { root.until = Date.now() + root.rests; root.rests = 0; root.now = Date.now() }
                else root.rests = Math.max(1, root.until - Date.now())
            }
        }
    }
    ListTool {
        id: page
        anchors.fill: parent
        focus: true
        title: "Workout"
        subtitle: root.rounds + " rounds in " + Logic.span(root.whole * 1000)
        Line { icon: "play"; kind: "plain"; title: "Start"; onActivated: root.start() }
        Line { icon: "barbell"; kind: "slider"; title: "Work"; from: 5; to: 300; step: 5; suffix: " s"; number: root.work; onMoved: n => root.work = n }
        Line { icon: "pause"; kind: "slider"; title: "Rest"; from: 0; to: 180; step: 5; suffix: " s"; number: root.rest; onMoved: n => root.rest = n }
        Line { icon: "repeat"; kind: "slider"; title: "Rounds"; from: 1; to: 30; step: 1; suffix: ""; number: root.rounds; onMoved: n => root.rounds = n }
        Heading { text: "Ready-made" }
        Repeater { model: [["Tabata", 20, 10, 8], ["Intervals", 40, 20, 10], ["Planks", 45, 15, 4], ["Stretching", 30, 5, 12]]
                   Line { required property var modelData; kind: "plain"; title: modelData[0]; value: modelData[1] + " s / " + modelData[2] + " s × " + modelData[3]; onActivated: { root.work = modelData[1]; root.rest = modelData[2]; root.rounds = modelData[3]; root.start() } } }
    }
    Column {
        visible: root.phase !== ""
        anchors.centerIn: parent
        spacing: 20
        TvText { anchors.horizontalCenter: parent.horizontalCenter; text: ({ready: "Get ready", work: "Work", rest: "Rest", done: "Well done!"})[root.phase] || ""; kind: "display"; color: root.phase === "work" ? Theme.accent : Theme.text }
        TvText { anchors.horizontalCenter: parent.horizontalCenter; visible: root.phase !== "done"; text: Math.max(0, Math.ceil((root.rests || root.until - root.now) / 1000)); font.pixelSize: 340; font.weight: Font.ExtraBold }
        TvText { anchors.horizontalCenter: parent.horizontalCenter; text: root.phase === "done" ? root.rounds + " rounds" : "Round " + root.round + " of " + root.rounds + (root.rests ? "  ·  paused" : ""); kind: "heading"; muted: true }
    }
}
