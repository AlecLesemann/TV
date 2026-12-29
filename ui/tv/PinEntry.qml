import QtQuick

// Four-digit PIN. The owner checks it and calls succeed() or fail("Wrong PIN").
//   PinEntry { id: pin; onEntered: value => ... }     pin.ask("Enter Alex's PIN")
Modal {
    id: root
    property string title
    property string message
    property string digits
    property bool busy: false
    signal entered(string pin)

    function ask(t, m) { title = t; message = m || ""; digits = ""; busy = false; keys.row = 1; keys.col = 1; open(); keys.forceActiveFocus() }
    function succeed() { busy = false; digits = ""; close() }
    function fail(m) { busy = false; message = m; digits = ""; shake.restart() }
    function add(d) {
        if (busy || digits.length >= 4) return
        digits += d
        if (digits.length === 4) { busy = true; entered(digits) }
    }
    Keys.onPressed: event => {
        event.accepted = true
        if (event.key === Qt.Key_Back) { if (!event.isAutoRepeat) { close(); dismissed() } }
        else if (event.key === Qt.Key_Backspace) digits = digits.slice(0, -1)
        else if (event.text >= "0" && event.text <= "9") add(event.text)
    }
    Column {
        anchors.centerIn: parent
        spacing: 36
        TvText { anchors.horizontalCenter: parent.horizontalCenter; text: root.title; kind: "title" }
        TvText { anchors.horizontalCenter: parent.horizontalCenter; text: root.message || " "; muted: true }
        Row {
            id: dots
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 28
            property real shift: 0
            transform: Translate { x: dots.shift }
            SequentialAnimation {
                id: shake
                NumberAnimation { target: dots; property: "shift"; to: 18; duration: 60 }
                NumberAnimation { target: dots; property: "shift"; to: -18; duration: 80 }
                NumberAnimation { target: dots; property: "shift"; to: 0; duration: 60 }
            }
            Repeater {
                model: 4
                Rectangle {
                    required property int index
                    width: 32; height: 32; radius: 16
                    color: index < root.digits.length ? Theme.text : "transparent"
                    border.width: 3
                    border.color: Theme.textDim
                }
            }
        }
        Keyboard {
            id: keys
            anchors.horizontalCenter: parent.horizontalCenter
            focus: true
            mode: "number"
            keySize: 104
            onTyped: d => root.add(d)
            onBackspace: root.digits = root.digits.slice(0, -1)
            onDone: if (root.digits.length < 4) shake.restart()
        }
    }
}
