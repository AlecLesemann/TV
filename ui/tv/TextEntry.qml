import QtQuick

// Full-screen text entry.
//   TextEntry { id: entry; onAccepted: text => ... }
//   entry.edit("Wi-Fi password", "", {password: true, hint: "Home network", done: "Connect", minLength: 8})
Modal {
    id: root
    property string title
    property string hint
    property string text
    property bool password: false
    property bool reveal: false
    property int caret: 0
    property int minLength: 0
    property int maxLength: 256
    property string doneText: "Done"
    readonly property bool valid: text.length >= minLength
    signal accepted(string text)
    scrim: Theme.highContrast ? "#000000" : "#eb080a11"

    function edit(t, value, o) {
        o = o || {}
        title = t; text = value || ""; caret = text.length
        hint = o.hint || ""; password = o.password === true; reveal = false
        doneText = o.done || "Done"; minLength = o.minLength || 0; maxLength = o.maxLength || 256
        keys.symbols = false; keys.row = 1; keys.col = 0
        keys.upper = o.capitalise === true && text === ""
        open()
        keys.forceActiveFocus()
    }
    function insert(s) {
        if (text.length + s.length > maxLength) return
        text = text.slice(0, caret) + s + text.slice(caret)
        caret += s.length
    }
    function erase() {
        if (caret === 0) return
        text = text.slice(0, caret - 1) + text.slice(caret)
        caret--
    }
    function submit() {
        if (!valid) { shake.restart(); return }
        const value = text
        close()
        accepted(value)
        if (password) text = ""
    }
    // A real keyboard: letters type, Enter on it still presses the highlighted key.
    Keys.onPressed: event => {
        event.accepted = true
        if (event.key === Qt.Key_Back) { if (!event.isAutoRepeat) { close(); dismissed() } }
        else if (event.key === Qt.Key_Backspace) erase()
        else if (event.key === Qt.Key_Tab) submit()
        else if (event.text.length === 1 && event.text >= " ") insert(event.text)
    }

    Column {
        anchors.centerIn: parent
        spacing: 32
        TvText { text: root.title; kind: "title"; width: keys.width }
        Rectangle {
            id: field
            width: keys.width
            height: 100
            radius: Theme.radius
            color: Theme.surface
            border.width: 2
            border.color: Theme.line
            SequentialAnimation {
                id: shake
                NumberAnimation { target: line; property: "x"; from: 28; to: 44; duration: 60 }
                NumberAnimation { target: line; property: "x"; to: 16; duration: 80 }
                NumberAnimation { target: line; property: "x"; to: 28; duration: 60 }
            }
            Item {
                id: line
                x: 28
                width: parent.width - 56 - (root.password ? 80 : 0)
                height: parent.height
                clip: true
                readonly property string shown: root.password && !root.reveal ? "•".repeat(root.text.length) : root.text
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    x: Math.min(0, line.width - before.implicitWidth - 40)
                    TvText { id: before; text: line.shown.slice(0, root.caret); kind: "heading"; elide: Text.ElideNone; font.weight: Font.DemiBold }
                    Rectangle {
                        width: 4; height: 48; radius: 2; color: Theme.accent
                        SequentialAnimation on opacity {
                            running: root.opened && !Theme.reduceMotion; loops: Animation.Infinite
                            PauseAnimation { duration: 500 } NumberAnimation { to: 0; duration: 80 }
                            PauseAnimation { duration: 400 } NumberAnimation { to: 1; duration: 80 }
                        }
                    }
                    TvText { text: line.shown.slice(root.caret); kind: "heading"; elide: Text.ElideNone; font.weight: Font.DemiBold }
                }
                TvText { visible: root.text === ""; x: 14; anchors.verticalCenter: parent.verticalCenter; text: root.hint; dim: true }
            }
            TvButton {
                id: eye
                visible: root.password
                anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                icon: root.reveal ? "eye-slash" : "eye"
                onActivated: root.reveal = !root.reveal
                Keys.onDownPressed: keys.forceActiveFocus()
                Keys.onLeftPressed: keys.forceActiveFocus()
            }
        }
        Keyboard {
            id: keys
            focus: true
            keySize: 96
            doneText: root.doneText
            onTyped: s => root.insert(s)
            onBackspace: root.erase()
            onCaret: d => root.caret = Math.max(0, Math.min(root.text.length, root.caret + d))
            onDone: root.submit()
            Keys.onUpPressed: if (root.password) eye.forceActiveFocus()
        }
    }
}
