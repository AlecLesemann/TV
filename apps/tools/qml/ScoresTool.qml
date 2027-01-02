import QtQuick
import TV.UI

// Left and Right choose a player, Up and Down count, OK has the rest.
FocusScope {
    id: root
    readonly property var players: App.value("scores")
    property int at: 0
    readonly property int best: Math.max(...players.map(p => p[1]))
    focus: true
    Accessible.name: (players[at] || [""])[0] + " " + (players[at] || ["", 0])[1]
    function put(i, name, score) { App.set("scores", players.map((p, k) => k === i ? [name, score] : p)) }
    function count(by) { const p = players[at]; if (p) put(at, p[0], p[1] + by) }
    Keys.onLeftPressed: at = Math.max(0, at - 1)
    Keys.onRightPressed: at = Math.min(players.length - 1, at + 1)
    Keys.onUpPressed: count(1)
    Keys.onDownPressed: count(-1)
    Keys.onPressed: event => {
        if (event.key !== Qt.Key_Return || event.isAutoRepeat) return
        event.accepted = true
        const p = players[at]
        App.choose(p[0], ["Change the name", "Add 5", "Add 10"].concat(players.length < 6 ? ["Add a player"] : []).concat(players.length > 2 ? ["Remove this one"] : []).concat(["Everybody back to 0"]), -1, (i, o) => {
            const what = o && o.text || o
            if (i === 0) App.edit("Name", p[0], {minLength: 1, maxLength: 16, done: "Save", capitalise: true}, n => put(at, n, p[1]))
            else if (i === 1 || i === 2) count(i * 5)
            else if (i < 0) return
            else if (what === "Add a player") App.edit("Name", "", {minLength: 1, maxLength: 16, done: "Add", capitalise: true}, n => App.set("scores", players.concat([[n, 0]])))
            else if (what === "Remove this one") { const rest = players.filter((x, k) => k !== at); at = Math.max(0, at - 1); App.set("scores", rest) }
            else App.set("scores", players.map(x => [x[0], 0]))
        })
    }
    TvText { text: "Scoreboard"; kind: "title"; anchors.horizontalCenter: parent.horizontalCenter }
    Row {
        anchors.centerIn: parent
        spacing: 28
        Repeater {
            model: root.players.length
            Rectangle {
                id: card
                required property int index
                readonly property var p: root.players[index] || ["", 0]
                readonly property bool lit: index === root.at
                width: Math.min(480, (root.width - 28 * (root.players.length - 1)) / root.players.length); height: 560
                radius: Theme.radiusLarge
                color: lit ? Theme.focusFill : Theme.surface
                border { width: lit ? Theme.focusBorder : 0; color: Theme.ringColor }
                MouseArea { anchors.fill: parent; onClicked: root.at = card.index }
                TvText { anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 44 } width: Math.min(implicitWidth, parent.width - 40); text: card.p[0]; kind: "heading"; color: card.lit ? Theme.focusText : Theme.text }
                TvText { anchors.centerIn: parent; text: card.p[1]; font.pixelSize: root.players.length > 3 ? 130 : 220; font.weight: Font.ExtraBold; color: card.lit ? Theme.focusText : Theme.text }
                Icon { anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 40 } visible: card.p[1] === root.best && root.players.some(x => x[1] !== root.best); name: "crown-simple"; size: 64; filled: true; color: "#d9a520" }
            }
        }
    }
    TvText { anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 36 } text: "Up and Down count  ·  Left and Right choose  ·  OK for more"; kind: "caption"; dim: true }
}
