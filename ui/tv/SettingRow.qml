import QtQuick

// One line of a settings list.
//   kind "link":   OK emits activated(); `value` is shown before the arrow
//   kind "toggle": OK emits toggled(next); bind `checked`
//   kind "slider": Left and Right emit moved(next); bind `number`, set from, to, step
//   kind "info":   shows `value`; can be focused so that it can be read, but does nothing
Focusable {
    id: root
    property string title
    property string description
    property string icon
    property string kind: "link"
    property string value
    property bool checked: false
    property real number: 0
    property real from: 0
    property real to: 100
    property real step: 5
    property string suffix: "%"
    property bool danger: false
    property bool busy: false
    signal toggled(bool next)
    signal moved(real next)

    implicitWidth: ListView.view ? ListView.view.width : 960
    implicitHeight: Math.max(88, words.implicitHeight + 36)
    readonly property color ink: focused ? (danger ? "#b3202a" : Theme.focusText) : danger ? Theme.danger : Theme.text
    readonly property color inkMuted: focused ? Theme.focusTextMuted : Theme.textDim
    opacity: enabled ? 1 : 0.4
    Accessible.name: title + (value ? ", " + value : kind === "toggle" ? (checked ? ", on" : ", off") : "")

    onActivated: if (kind === "toggle") toggled(!checked)
    Keys.onLeftPressed: event => { if (kind === "slider") nudge(-1); else event.accepted = false }
    Keys.onRightPressed: event => { if (kind === "slider") nudge(1); else event.accepted = false }
    function nudge(direction) {
        const next = Math.min(to, Math.max(from, number + direction * step))
        if (next !== number)
            moved(next)
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.radius
        color: Theme.focusFill
        opacity: root.focused ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
    }
    Icon {
        id: glyph
        visible: root.icon !== ""
        x: 28
        anchors.verticalCenter: parent.verticalCenter
        name: root.icon
        size: 38
        color: root.ink
        filled: root.focused
    }
    Column {
        id: words
        anchors {
            left: parent.left; leftMargin: root.icon ? 92 : 28
            right: trailing.left; rightMargin: 24
            verticalCenter: parent.verticalCenter
        }
        spacing: 2
        TvText { width: parent.width; text: root.title; color: root.ink }
        TvText {
            width: parent.width
            visible: text !== ""
            text: root.description
            kind: "caption"
            color: root.inkMuted
            wrapMode: Text.WordWrap
            maximumLineCount: 3
        }
    }
    Row {
        id: trailing
        anchors { right: parent.right; rightMargin: 28; verticalCenter: parent.verticalCenter }
        spacing: 16
        ProgressLine {
            visible: root.kind === "slider"
            width: 260
            height: 10
            anchors.verticalCenter: parent.verticalCenter
            value: (root.number - root.from) / Math.max(0.0001, root.to - root.from)
            color: root.focused ? "#33101420" : Theme.surfaceStrong
        }
        TvText {
            visible: text !== ""
            text: root.kind === "slider" ? Math.round(root.number * 100) / 100 + root.suffix : root.value
            color: root.inkMuted
            width: Math.min(implicitWidth, root.width * 0.42)
            anchors.verticalCenter: parent.verticalCenter
        }
        Toggle {
            visible: root.kind === "toggle"
            on: root.checked
            onLight: root.focused
            anchors.verticalCenter: parent.verticalCenter
        }
        Spinner { visible: root.busy; size: 32; color: root.ink; anchors.verticalCenter: parent.verticalCenter }
        Icon {
            visible: root.kind === "link" && !root.busy
            name: "caret-right"
            size: 28
            color: root.inkMuted
            anchors.verticalCenter: parent.verticalCenter
        }
    }
}
