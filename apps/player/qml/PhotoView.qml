import QtQuick
import TV.System
import TV.UI

// Left and Right change the picture, OK starts and stops the slide show.
FocusScope {
    id: root
    required property var player
    required property var app
    property bool slideshow: false
    property bool viaMpv: false            // formats that Qt cannot read, such as HEIC
    property var _playback: null
    focus: true

    function show(p) {
        _playback = p
        viaMpv = false
        const next = front === a ? b : a
        next.source = p.url.startsWith("/") ? "file://" + p.url.split("/").map(encodeURIComponent).join("/") : p.url
        front = next
        caption.opacity = slideshow ? 0 : 1
        fade.restart()
        if (slideshow) timer.restart()
    }
    property Image front: a

    Keys.onPressed: event => {
        const again = event.isAutoRepeat
        event.accepted = true
        switch (event.key) {
        case Qt.Key_Back: if (!again) app.leave(); break
        case Qt.Key_Left: case Qt.Key_MediaPrevious: if (app.hasPrevious && ready) app.openId(app.queue[app.index - 1], false, false); break
        case Qt.Key_Right: case Qt.Key_MediaNext: if (ready) app.next(); break
        case Qt.Key_Return: case Qt.Key_Space: case Qt.Key_MediaTogglePlayPause: case Qt.Key_MediaPlay: case Qt.Key_MediaPause:
            if (again) return
            slideshow = !slideshow
            notice.text = slideshow ? "Slide show" : "Slide show stopped"
            notice.opacity = 1; gone.restart()
            break
        case Qt.Key_MediaStop: app.leave(); break
        default: event.accepted = false
        }
    }
    // Holding a key waits for each picture instead of queueing up.
    readonly property bool ready: viaMpv || front.status === Image.Ready || front.status === Image.Error
    Timer {
        id: timer
        interval: 6000
        running: root.slideshow && root.ready
        onTriggered: { if (root.app.index + 1 < root.app.queue.length) root.app.next(); else root.app.openId(root.app.queue[0], false, false) }
    }
    component Picture: Image {
        id: picture
        anchors.fill: parent
        asynchronous: true
        cache: false
        autoTransform: true
        fillMode: Image.PreserveAspectFit
        // Enough for the screen; a 50-megapixel photo must not fill the memory.
        sourceSize: Qt.size(root.width * Screen.height / 1080, root.height * Screen.height / 1080)
        opacity: root.front === picture && status === Image.Ready ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }
        onStatusChanged: {
            if (status !== Image.Error || root.front !== picture) return
            root.viaMpv = true
            root.player.load(root._playback.url, root._playback.headers || {}, [], 0, true)
        }
    }
    Picture { id: a }
    Picture { id: b }

    Item {
        id: caption
        anchors.fill: parent
        opacity: 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        Timer { id: fade; interval: 3000; onTriggered: caption.opacity = 0 }
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 220
            gradient: Gradient { GradientStop { position: 0; color: "transparent" } GradientStop { position: 1; color: "#b3000000" } }
        }
        Column {
            anchors { left: parent.left; bottom: parent.bottom; leftMargin: Theme.marginX; bottomMargin: Theme.marginY }
            TvText { text: root.app.item ? root.app.item.title : "" }
            TvText { kind: "caption"; muted: true; text: (root.app.index + 1) + " of " + root.app.queue.length + "  ·  OK for a slide show" }
        }
    }
    TvText {
        id: notice
        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 90 }
        kind: "heading"
        opacity: 0
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        Timer { id: gone; interval: 1500; onTriggered: notice.opacity = 0 }
    }
}
