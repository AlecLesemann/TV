import QtQuick
import TV.UI

FocusScope {
    id: root
    property int count: 2
    property var faces: [3, 5]
    property string coin: ""
    property int turns: 0
    property bool flipping: false
    readonly property var dots: [[], [4], [0, 8], [0, 4, 8], [0, 2, 6, 8], [0, 2, 4, 6, 8], [0, 2, 3, 5, 6, 8]]
    function throwDice() { return Array.from({length: count}, () => 1 + Math.floor(Math.random() * 6)) }
    function roll() { coin = ""; flipping = false; turns = 10; wheel.restart() }
    function flip() { coin = "Heads"; flipping = true; turns = 10; wheel.restart() }
    function resize(by) { count = Math.max(1, Math.min(6, count + by)); coin = ""; faces = throwDice() }
    Timer { id: wheel; interval: 80; onTriggered: { if (root.flipping) root.coin = Math.random() < 0.5 ? "Heads" : "Tails"; else root.faces = root.throwDice(); if (--root.turns > 0) restart() } }
    TvText { text: "Dice and coin"; kind: "title"; anchors.horizontalCenter: parent.horizontalCenter }
    Row {
        visible: root.coin === ""
        anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter; verticalCenterOffset: -60 }
        spacing: 40
        Repeater {
            model: root.faces.length
            Rectangle {
                id: die
                required property int index
                readonly property int face: root.faces[index] || 1
                width: 220; height: 220; radius: 36
                color: "#f4f4f0"
                rotation: wheel.running ? (root.turns % 2 ? 9 : -9) : 0
                Grid { anchors.centerIn: parent; columns: 3; spacing: 16; Repeater { model: 9; Rectangle { required property int index; width: 44; height: 44; radius: 22; color: "#16181d"; opacity: root.dots[die.face].indexOf(index) >= 0 ? 1 : 0 } } }
            }
        }
    }
    Rectangle {
        visible: root.coin !== ""
        anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter; verticalCenterOffset: -60 }
        width: 340; height: 340; radius: 170
        color: "#d9b44a"; border { width: 14; color: "#b38d2c" }
        transform: Scale { origin.x: 170; xScale: wheel.running ? (root.turns % 2 ? 0.25 : 0.8) : 1 }
        TvText { anchors.centerIn: parent; text: root.coin; kind: "title"; color: "#4a3706" }
    }
    TvText { anchors { horizontalCenter: parent.horizontalCenter; bottom: buttons.top; bottomMargin: 60 } visible: !wheel.running; text: root.coin ? "" : (root.count > 1 ? "Together " + root.faces.reduce((a, b) => a + b, 0) : ""); kind: "title" }
    Row {
        id: buttons
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 60 }
        spacing: 24
        TvButton { id: roll; focus: true; icon: "dice-five"; text: "Roll"; KeyNavigation.right: flip; onActivated: root.roll() }
        TvButton { id: flip; icon: "coin-vertical"; text: "Flip a coin"; KeyNavigation.right: less; onActivated: root.flip() }
        TvButton { id: less; icon: "minus"; text: "One less"; KeyNavigation.right: more; onActivated: root.resize(-1) }
        TvButton { id: more; icon: "plus"; text: "One more"; onActivated: root.resize(1) }
    }
}
