import QtQuick

// On-screen keyboard for the D-pad. A real keyboard works at the same time (see TextEntry).
// `mode` is "text", "search" (compact, lower case) or "number".
FocusScope {
    id: root
    property string mode: "text"
    property string doneText: "Done"
    property bool upper: false
    property bool symbols: false
    signal typed(string text)
    signal backspace()
    signal clear()
    signal caret(int direction)
    signal done()

    readonly property var letters: ["1234567890", "qwertyuiop", "asdfghjkl-", "zxcvbnm_.@"]
    readonly property var signs: ["1234567890", "!?#$%&*()=", "+/\\|:;\"',~", "<>[]{}^`€é"]
    readonly property var grid: mode === "search" ? ["abcdef", "ghijkl", "mnopqr", "stuvwx", "yz1234", "567890"]
                              : mode === "number" ? ["123", "456", "789"] : symbols ? signs : letters
    readonly property var actions: mode === "search"
        ? [{id: "space", icon: "", text: "Space", w: 3}, {id: "back", icon: "backspace", w: 1.5}, {id: "clear", icon: "trash", w: 1.5}]
        : mode === "number"
        ? [{id: "back", icon: "backspace", w: 1}, {id: "0", text: "0", w: 1}, {id: "done", icon: "check", w: 1}]
        : [{id: "shift", icon: "arrow-fat-up", w: 1}, {id: "symbols", text: symbols ? "abc" : "#+=", w: 1.25},
           {id: "left", icon: "caret-left", w: 1}, {id: "right", icon: "caret-right", w: 1},
           {id: "space", text: "Space", w: 2.75}, {id: "back", icon: "backspace", w: 1}, {id: "done", text: doneText, w: 2}]
    readonly property int columns: grid[0].length
    property int row: mode === "text" ? 1 : 0
    property int col: 0
    property real keySize: 84
    property real keyGap: 10
    implicitWidth: columns * keySize + (columns - 1) * keyGap
    implicitHeight: (grid.length + 1) * keySize + grid.length * keyGap

    // Where an action key starts, in columns, so that Up and Down land on what is visually nearest.
    function actionStart(i) { let x = 0; for (let k = 0; k < i; k++) x += actions[k].w; return x }
    function actionAt(c) {
        for (let i = 0; i < actions.length; i++)
            if (c + 0.5 < actionStart(i) + actions[i].w)
                return i
        return actions.length - 1
    }
    function press() {
        if (row < grid.length) {
            const ch = grid[row][col]
            typed(upper ? ch.toUpperCase() : ch)
            upper = false
            return
        }
        const a = actions[col].id
        if (a === "space") typed(" ")
        else if (a === "0") typed("0")
        else if (a === "back") backspace()
        else if (a === "clear") clear()
        else if (a === "done") done()
        else if (a === "shift") upper = !upper
        else if (a === "symbols") symbols = !symbols
        else if (a === "left") caret(-1)
        else if (a === "right") caret(1)
    }
    // The keyboard moves first. What it has no use for, such as Right at its edge, goes on to the Keys handlers of whoever uses
    // it. Handlers on the keyboard itself would otherwise come before its own and keep the arrows from it.
    Keys.forwardTo: [moves]
    Item {
        id: moves
        Keys.onPressed: event => {
            const onActions = row === grid.length
            event.accepted = true
            switch (event.key) {
            case Qt.Key_Left:
                if (col > 0) col--; else event.accepted = false
                break
            case Qt.Key_Right:
                if (col < (onActions ? actions.length : columns) - 1) col++; else event.accepted = false
                break
            case Qt.Key_Up:
                if (onActions) { col = Math.min(columns - 1, Math.floor(actionStart(col) + (actions[col].w - 1) / 2 + 0.01)); row-- }
                else if (row > 0) row--
                else event.accepted = false
                break
            case Qt.Key_Down:
                if (onActions) event.accepted = false
                else if (row === grid.length - 1) { col = actionAt(col); row++ }
                else row++
                break
            case Qt.Key_Return:
                if (!event.isAutoRepeat || (onActions && actions[col].id === "back")) press()
                break
            default:
                event.accepted = false
            }
        }
    }

    component Key: Rectangle {
        id: key
        property int r
        property int c
        property string label
        property string icon
        readonly property bool here: root.activeFocus && root.row === r && root.col === c
        height: root.keySize
        radius: Math.min(14, Theme.radius)
        border.width: here ? Theme.focusBorder : 0
        border.color: Theme.ringColor
        color: here ? Theme.focusFill : Theme.surface
        scale: here ? 1.08 : 1
        z: here ? 1 : 0
        Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.easing } }
        TvText {
            anchors.centerIn: parent
            visible: !key.icon
            text: key.label
            font.pixelSize: 32
            color: key.here ? Theme.focusText : Theme.text
        }
        Icon {
            anchors.centerIn: parent
            visible: key.icon !== ""
            name: key.icon
            size: 34
            filled: key.icon === "arrow-fat-up" && root.upper
            color: key.here ? Theme.focusText : Theme.text
        }
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            onPositionChanged: mouse => {
                if (Pointer.moved(mapToGlobal(mouse.x, mouse.y))) { root.forceActiveFocus(); root.row = key.r; root.col = key.c }
            }
            onClicked: { root.forceActiveFocus(); root.row = key.r; root.col = key.c; root.press() }
        }
    }
    Column {
        spacing: root.keyGap
        Repeater {
            model: root.grid
            Row {
                id: line
                required property int index
                required property string modelData
                spacing: root.keyGap
                Repeater {
                    model: line.modelData.length
                    Key {
                        required property int index
                        r: line.index
                        c: index
                        width: root.keySize
                        label: root.upper ? line.modelData[index].toUpperCase() : line.modelData[index]
                    }
                }
            }
        }
        Row {
            spacing: root.keyGap
            Repeater {
                model: root.actions
                Key {
                    required property int index
                    required property var modelData
                    r: root.grid.length
                    c: index
                    width: modelData.w * root.keySize + (modelData.w - 1) * root.keyGap
                    label: modelData.text || ""
                    icon: modelData.icon || ""
                }
            }
        }
    }
}
