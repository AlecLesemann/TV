import QtQuick
import TV.UI
import "logic.js" as Logic

FocusScope {
    id: root
    property string sum: ""
    property bool done: false
    property var past: []
    readonly property var result: Logic.calculate(sum)
    readonly property var pad: ["C", "(", ")", "⌫", "7", "8", "9", "÷", "4", "5", "6", "×", "1", "2", "3", "−", "0", ".", "%", "+"]
    function press(k) {
        if (k === "C") sum = ""
        else if (k === "⌫") sum = sum.slice(0, -1)
        else if (k === "=") {
            if (result === null || sum === "") return
            past = [[sum, Logic.show(result)]].concat(past).slice(0, 7)
            sum = String(Number(result.toPrecision(12))).replace("-", "−")
            done = true
            return
        } else if (sum.length < 60) sum = (done && /[\d.(]/.test(k) ? "" : sum) + k
        done = false
    }
    Keys.onPressed: event => {
        const k = ({"*": "×", "/": "÷", "-": "−", ",": ".", "=": "="})[event.text] || event.text
        if (event.key === Qt.Key_Backspace) { event.accepted = true; press("⌫") }
        else if (k === "=" || k && k.length === 1 && "0123456789().%+×÷−".indexOf(k) >= 0) { event.accepted = true; press(k) }
    }
    TvText { id: head; text: "Calculator"; kind: "title"; x: 200 }
    Rectangle {
        id: screen
        x: 200; y: 100
        width: 700; height: 190
        radius: Theme.radius
        color: Theme.surface
        TvText { anchors { right: parent.right; rightMargin: 28; top: parent.top; topMargin: 24 } width: parent.width - 56; horizontalAlignment: Text.AlignRight; elide: Text.ElideLeft; text: root.sum || "0"; kind: "title" }
        TvText { anchors { right: parent.right; rightMargin: 28; bottom: parent.bottom; bottomMargin: 20 } text: root.done || root.result === null ? "" : "= " + Logic.show(root.result); kind: "heading"; muted: true }
    }
    Grid {
        id: keys
        x: 200; y: 312
        columns: 4
        spacing: 14
        Repeater {
            id: buttons
            model: root.pad
            TvButton {
                required property int index
                required property string modelData
                width: (700 - 3 * 14) / 4; height: 92
                text: modelData
                focus: index === 9
                checked: index % 4 === 3
                onActivated: root.press(modelData)
                Keys.onLeftPressed: if (index % 4) buttons.itemAt(index - 1).forceActiveFocus()
                Keys.onRightPressed: if (index % 4 < 3) buttons.itemAt(index + 1).forceActiveFocus()
                Keys.onUpPressed: if (index > 3) buttons.itemAt(index - 4).forceActiveFocus()
                Keys.onDownPressed: if (index < 16) buttons.itemAt(index + 4).forceActiveFocus(); else equals.forceActiveFocus()
            }
        }
    }
    TvButton { id: equals; x: 200; y: keys.y + keys.height + 14; width: 700; height: 92; text: "="; primary: true; onActivated: root.press("="); Keys.onUpPressed: buttons.itemAt(17).forceActiveFocus() }
    Column {
        x: 1000; y: 100
        width: parent.width - 1000
        spacing: 22
        TvText { text: "Before"; kind: "caption"; dim: true; visible: root.past.length > 0 }
        Repeater {
            model: root.past
            Column { required property var modelData; TvText { width: 680; text: modelData[0]; kind: "caption"; muted: true } TvText { text: "= " + modelData[1]; kind: "heading" } }
        }
    }
}
