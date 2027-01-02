import QtQuick
import TV.System
import TV.UI

// Controls over the video. Left and Right seek at any time, OK pauses, Up or Down opens the buttons, Back hides them
// and then leaves.
FocusScope {
    id: root
    required property var player
    required property var app
    property bool shown: false             // the control bar
    property bool seekOnly: false          // only the time line, while seeking from the bare picture
    property real target: -1               // where a seek will land, seconds
    property real resumedAt: 0
    readonly property real at: target >= 0 ? target : player.position
    readonly property var subs: player.tracks.filter(t => t.type === "sub")
    readonly property var audios: player.tracks.filter(t => t.type === "audio")

    function reset(start) {
        shown = false; seekOnly = false; target = -1; resumedAt = start
        next.opened = false; next.dismissed = false; smooth.told = false; smooth.base = 0
        panel.close(); skip.dismissed = null
        if (start > 0) { notice.show("Resumed at " + time(start), 4000) }
    }
    function time(s) {
        s = Math.max(0, Math.floor(s))
        const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, x = String(s % 60).padStart(2, "0")
        return h ? h + ":" + String(m).padStart(2, "0") + ":" + x : m + ":" + x
    }
    function show(focusButtons) {
        shown = true; seekOnly = false
        hide.restart()
        if (focusButtons) playButton.forceActiveFocus()
    }
    // Subtitles move up while the time line is on screen.
    readonly property bool covered: shown || seekOnly
    onCoveredChanged: player.set("sub-pos", covered ? 84 : 100)
    function hideNow() { shown = false; seekOnly = false; (skip.shown ? skip : surface).forceActiveFocus() }
    function toggle() { commit(); player.paused = !player.paused; if (player.paused) show(true); else hide.restart() }
    // Holding the key speeds up.
    property int held: 0
    function nudge(direction, repeating, step) {
        if (player.duration <= 0) return
        held = repeating ? held + 1 : 0
        const by = step || (held > 40 ? 120 : held > 20 ? 60 : held > 8 ? 30 : 10)
        target = Math.max(0, Math.min(player.duration - 2, at + direction * by))
        if (!shown) seekOnly = true
        hide.restart(); land.restart()
    }
    function commit() { if (target >= 0) { land.stop(); player.seek(target); target = -1 } }
    Timer { id: land; interval: 350; onTriggered: root.commit() }
    Timer { id: hide; interval: 4500; onTriggered: { if (root.seekOnly || (!root.player.paused && !panel.opened)) root.hideNow() } }

    Keys.onPressed: event => {
        event.accepted = true
        const again = event.isAutoRepeat
        hide.restart()
        switch (event.key) {
        case Qt.Key_Back:
            if (again) return
            if (next.opened) next.cancel()
            else if (shown && !player.paused) hideNow()
            else app.leave()
            break
        case Qt.Key_MediaTogglePlayPause: case Qt.Key_MediaPlay: case Qt.Key_MediaPause: if (!again) toggle(); break
        case Qt.Key_MediaStop: app.leave(); break
        case Qt.Key_AudioForward: nudge(1, again, 30); break
        case Qt.Key_AudioRewind: nudge(-1, again, 30); break
        case Qt.Key_MediaNext: if (!again) app.next(); break
        case Qt.Key_MediaPrevious: if (!again) app.previous(); break
        case Qt.Key_Menu: if (!again) panel.main(); break
        default: event.accepted = false
        }
    }

    // The bare picture.
    Item {
        id: surface
        anchors.fill: parent
        focus: true
        Keys.onLeftPressed: event => root.nudge(-1, event.isAutoRepeat)
        Keys.onRightPressed: event => root.nudge(1, event.isAutoRepeat)
        Keys.onUpPressed: root.show(true)
        Keys.onDownPressed: root.show(true)
        Keys.onReturnPressed: event => { if (!event.isAutoRepeat) root.toggle() }
        Keys.onSpacePressed: event => { if (!event.isAutoRepeat) root.toggle() }
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            onPositionChanged: mouse => { if (Pointer.moved(mapToGlobal(mouse.x, mouse.y)) && !root.shown && !panel.opened) root.show(true) }
            onClicked: root.toggle()
        }
    }

    // ---- control bar ----
    Item {
        id: bar
        anchors.fill: parent
        opacity: root.shown || root.seekOnly ? 1 : 0
        visible: root.shown || root.seekOnly || opacity > 0   // at once: key navigation skips invisible items
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        Rectangle {
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: 260
            visible: root.shown
            gradient: Gradient { GradientStop { position: 0; color: "#cc000000" } GradientStop { position: 1; color: "transparent" } }
        }
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 460
            gradient: Gradient { GradientStop { position: 0; color: "transparent" } GradientStop { position: 1; color: "#e6000000" } }
        }
        Column {
            visible: root.shown
            x: Theme.marginX; y: Theme.marginY
            width: parent.width - 2 * Theme.marginX - 260
            spacing: 6
            TvText { width: parent.width; kind: "title"; text: root.app.item ? root.app.item.title : "" }
            TvText { width: parent.width; muted: true; text: root.app.item ? root.app.item.subtitle || "" : "" }
        }
        TvText {
            visible: root.shown
            anchors { right: parent.right; rightMargin: Theme.marginX; top: parent.top; topMargin: Theme.marginY + 10 }
            kind: "heading"; muted: true
            text: Clock.time
        }
        Item {
            id: line
            anchors { left: parent.left; right: parent.right; bottom: buttons.top; bottomMargin: 36; leftMargin: Theme.marginX; rightMargin: Theme.marginX }
            height: 60
            readonly property real part: root.player.duration > 0 ? Math.min(1, root.at / root.player.duration) : 0
            TvText { id: now; text: root.time(root.at); anchors.verticalCenter: parent.verticalCenter; width: 130 }
            Item {
                id: track
                anchors { left: now.right; right: left.left; leftMargin: 12; rightMargin: 24; verticalCenter: parent.verticalCenter }
                height: 10
                ProgressLine { anchors.fill: parent; value: line.part }
                Repeater {
                    model: root.player.chapters.length > 1 && root.player.chapters.length < 60 ? root.player.chapters : []
                    Rectangle {
                        required property var modelData
                        x: track.width * modelData.time / Math.max(1, root.player.duration)
                        width: 3; height: parent.height
                        visible: modelData.time > 0
                        color: "#b3000000"
                    }
                }
                Rectangle {
                    x: track.width * line.part - width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    width: root.target >= 0 ? 34 : 24; height: width; radius: width / 2
                    color: Theme.text
                }
                MouseArea { anchors.fill: parent; anchors.margins: -24; onClicked: mouse => { root.target = Math.max(0, Math.min(1, (mouse.x - 24) / track.width)) * root.player.duration; root.commit() } }
            }
            TvText { id: left; anchors { right: parent.right; verticalCenter: parent.verticalCenter } text: "-" + root.time(root.player.duration - root.at); width: 140; horizontalAlignment: Text.AlignRight; muted: true }
        }
        Row {
            id: buttons
            anchors { left: parent.left; leftMargin: Theme.marginX; bottom: parent.bottom; bottomMargin: Theme.marginY + 10 }
            spacing: 20
            opacity: root.shown ? 1 : 0
            enabled: root.shown
            readonly property var all: [previousButton, playButton, nextButton, skipButton, restartButton, subsButton, audioButton, moreButton]
            function step(d) {
                let i = all.findIndex(b => b.activeFocus) + d
                while (i >= 0 && i < all.length && !(all[i].visible && all[i].enabled)) i += d
                if (i >= 0 && i < all.length) all[i].forceActiveFocus()
            }
            Keys.onLeftPressed: step(-1)
            Keys.onRightPressed: step(1)
            Keys.onUpPressed: root.hideNow()
            Keys.onDownPressed: root.hideNow()
            TvButton { id: previousButton; icon: "skip-back"; visible: root.app.queue.length > 1; enabled: root.app.hasPrevious; Accessible.name: "Previous"; onActivated: root.app.previous() }
            TvButton { id: playButton; icon: root.player.paused ? "play" : "pause"; primary: true; Accessible.name: root.player.paused ? "Play" : "Pause"; onActivated: root.toggle() }
            TvButton { id: nextButton; icon: "skip-forward"; visible: root.app.queue.length > 1; enabled: root.app.hasNext; Accessible.name: "Next"; onActivated: root.app.next() }
            TvButton { id: skipButton; icon: "fast-forward"; text: skip.label; visible: skip.label !== ""; onActivated: skip.go() }
            TvButton { id: restartButton; icon: "arrow-counter-clockwise"; text: "Start over"; onActivated: { root.target = -1; root.player.seek(0); root.player.paused = false } }
            TvButton { id: subsButton; icon: "subtitles"; text: "Subtitles"; onActivated: panel.subtitles() }
            TvButton { id: audioButton; icon: "speaker-high"; text: "Audio"; visible: root.audios.length > 1; onActivated: panel.audio() }
            TvButton { id: moreButton; icon: "dots-three"; Accessible.name: "More"; onActivated: panel.main() }
        }
    }

    // ---- skipping the intro and the credits, where a server marks them ----
    // OK skips while the button shows by itself, for the first seconds. Afterwards it is among the other buttons.
    TvButton {
        id: skip
        readonly property var marker: { const ms = root.player.position * 1000; return (root.app.playback && root.app.playback.markers || []).find(m => ms >= m.start_ms && ms < m.end_ms - 1500) || null }
        readonly property bool last: !!marker && marker.end_ms > root.player.duration * 1000 - 5000
        readonly property string label: !marker ? "" : marker.kind === "intro" ? "Skip intro" : root.app.hasNext ? "Next episode" : last ? "" : "Skip credits"
        property var dismissed: null
        readonly property bool shown: label !== "" && dismissed !== marker && !root.shown && !root.seekOnly && !next.opened
        function go() {
            const m = marker
            dismissed = m
            if (!m) return
            if (m.kind === "credits" && root.app.hasNext) root.app.finishAndNext()
            else { root.target = -1; root.player.seek(m.end_ms / 1000) }
            root.hideNow()
        }
        anchors { right: parent.right; rightMargin: Theme.marginX; bottom: parent.bottom; bottomMargin: Theme.marginY + 40 }
        icon: "fast-forward"; text: label; primary: true
        visible: shown; enabled: shown
        onShownChanged: {
            if (shown) { wait.restart(); if (surface.activeFocus) forceActiveFocus() }
            else if (activeFocus) surface.forceActiveFocus()
        }
        onActivated: go()
        Timer { id: wait; interval: 10000; onTriggered: skip.dismissed = skip.marker }
        Keys.onLeftPressed: event => root.nudge(-1, event.isAutoRepeat)
        Keys.onRightPressed: event => root.nudge(1, event.isAutoRepeat)
        Keys.onUpPressed: root.show(true)
        Keys.onDownPressed: root.show(true)
        Keys.onBackPressed: dismissed = marker
    }

    // ---- what to choose ----
    Dialog {
        id: panel
        scrim: "#80000000"
        property var act: null
        onChosen: (i, o) => { if (o.run) o.run() }
        onClosed: hide.restart()
        function trackName(t, n) {
            const parts = [t.language ? root.player.languageName(t.language) : "", t.title].filter((x, i, a) => x && a.indexOf(x) === i)
            const extra = t.type === "audio" ? [String(t.codec).toUpperCase(), t.channels > 6 ? "7.1" : t.channels > 2 ? "5.1" : ""].filter(x => x).join(" ") : [t.forced ? "Forced" : "", t.external ? "Separate file" : ""].filter(x => x).join(" · ")
            return {text: parts.join(" · ") || "Track " + n, description: extra}
        }
        function subtitles() {
            const list = [{text: "Off", run: () => { root.player.set("sid", "no"); Settings.set("subtitles.enabled", false) }}]
            for (const t of root.subs) list.push(Object.assign(trackName(t, list.length), {run: () => {
                root.player.set("sid", t.id)
                Settings.set("subtitles.enabled", true)
                if (t.language) Settings.set("subtitles.language", t.language)
            }}))
            choose("Subtitles", list, 1 + root.subs.findIndex(t => t.selected), root.subs.length ? "" : "This video has no subtitles.")
        }
        function audio() {
            choose("Audio", root.audios.map((t, i) => Object.assign(trackName(t, i + 1), {run: () => {
                root.player.set("aid", t.id)
                if (t.language) Settings.set("audio.language", t.language)
            }})), root.audios.findIndex(t => t.selected))
        }
        function chapters() {
            const c = root.player.chapters
            let now = 0
            c.forEach((x, i) => { if (x.time <= root.player.position + 1) now = i })
            choose("Chapters", c.map((x, i) => ({text: x.title || "Chapter " + (i + 1), description: root.time(x.time), run: () => root.player.seek(x.time)})), now)
        }
        function speed() {
            const v = [0.5, 0.75, 1, 1.25, 1.5, 2]
            choose("Speed", v.map(s => ({text: s === 1 ? "Normal" : s + "×", run: () => root.player.set("speed", s)})), v.indexOf(root.player.get("speed")))
        }
        function size() {
            const v = [60, 80, 100, 125, 150, 200]
            choose("Subtitle size", v.map(s => ({text: s + "%", run: () => Settings.set("subtitles.size", s)})), v.indexOf(Settings.values["subtitles.size"]))
        }
        function delay(property, title) {
            const now = Math.round((root.player.get(property) || 0) * 10) / 10
            const v = [-0.5, -0.1, 0.1, 0.5]
            choose(title, v.map(d => ({text: (d < 0 ? "Earlier by " : "Later by ") + Math.abs(d) + " s", icon: d < 0 ? "caret-left" : "caret-right",
                run: () => { root.player.set(property, Math.round((now + d) * 10) / 10); delay(property, title); list(v.indexOf(d)) }})).concat([{text: "Reset", run: () => root.player.set(property, 0)}]), -1, "Now " + (now > 0 ? "+" : "") + now + " s")
        }
        function list(i) {}
        function info() {
            const v = root.player.video
            const heard = root.audios.find(t => t.selected)
            const hw = v.decoder && v.decoder !== "no"
            ask("About this video", [v.width ? v.width + " × " + v.height + (v.fps ? ", " + Math.round(v.fps * 100) / 100 + " frames per second" : "") : "", v.codec || "",
                "Decoded by the " + (hw ? "graphics chip" : "processor") + (root.player.dropped ? ", " + root.player.dropped + " frames dropped" : ""),
                heard ? "Sound: " + trackName(heard, 1).text + ", " + trackName(heard, 1).description : "", root.app.playback.converting ? "Converted by the server for this TV" : ""].filter(x => x).join("\n"), ["Close"])
        }
        function main() {
            const o = [{text: "Subtitles", icon: "subtitles", run: subtitles}]
            if (root.audios.length > 1) o.push({text: "Audio", icon: "speaker-high", run: audio})
            if (root.player.chapters.length > 1) o.push({text: "Chapters", icon: "list-bullets", run: chapters})
            o.push({text: "Speed", icon: "gauge", run: speed})
            if (root.subs.length) o.push({text: "Subtitle size", icon: "text-aa", run: size}, {text: "Subtitle timing", icon: "clock", run: () => delay("sub-delay", "Subtitle timing")})
            o.push({text: "Sound timing", icon: "waveform", run: () => delay("audio-delay", "Sound timing")}, {text: "About this video", icon: "info", run: info})
            ask("Options", "", o)
        }
    }

    // ---- next episode ----
    function upNext() {
        if (!app.hasNext || next.dismissed) return false
        next.count = 10
        next.opened = true
        next.forceActiveFocus()
        return true
    }
    Rectangle {
        id: next
        property bool opened: false
        property bool dismissed: false
        property int count: 10
        function cancel() { opened = false; root.app.leave() }
        function go() { opened = false; root.app.next() }
        anchors.fill: parent
        color: Theme.bg
        visible: opened
        enabled: opened
        focus: opened
        onActiveFocusChanged: if (activeFocus && !playNext.activeFocus && !stopHere.activeFocus) playNext.forceActiveFocus()
        Timer { interval: 1000; repeat: true; running: next.opened && root.app.foreground; onTriggered: { if (--next.count <= 0) next.go() } }
        Column {
            anchors.centerIn: parent
            spacing: 32
            TvText { kind: "title"; text: "Next in " + next.count; anchors.horizontalCenter: parent.horizontalCenter }
            Row {
                spacing: 24
                Keys.onLeftPressed: playNext.forceActiveFocus()
                Keys.onRightPressed: stopHere.forceActiveFocus()
                TvButton { id: playNext; icon: "play"; text: "Play now"; primary: true; onActivated: next.go() }
                TvButton { id: stopHere; text: "Stop here"; onActivated: next.cancel() }
            }
        }
    }

    // ---- short messages ----
    Rectangle {
        id: notice
        function show(text, ms) { words.text = text; opacity = 1; gone.interval = ms; gone.restart() }
        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 90 }
        width: words.implicitWidth + 72; height: words.implicitHeight + 36
        radius: height / 2
        color: "#d9141925"
        opacity: 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        TvText { id: words; anchors.centerIn: parent }
        Timer { id: gone; onTriggered: notice.opacity = 0 }
    }
    // Says why the picture stutters instead of leaving the viewer to wonder.
    Timer {
        id: smooth
        property int base: 0
        property bool told: false
        interval: 10000
        repeat: true
        running: root.app.isVideo && root.app.active && !told
        onTriggered: {
            const lost = root.player.dropped - base, frames = (root.player.video.fps || 25) * 10
            base = root.player.dropped
            if (lost > frames * 0.15) { told = true; notice.show("This video is too demanding for this TV, so some frames are skipped", 7000) }
        }
    }
}
