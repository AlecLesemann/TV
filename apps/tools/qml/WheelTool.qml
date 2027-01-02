import QtQuick
import TV.UI

// Names in a circle; a light runs around and slows down.
FocusScope {
    id: root
    readonly property var names: App.value("wheel")
    property int at: 0
    property int left_: 0
    property bool picked: false
    function spin() { if (names.length < 2 || left_) return; picked = false; left_ = names.length * 3 + Math.floor(Math.random() * names.length); light.interval = 50; light.restart() }
    Timer { id: light; onTriggered: { root.at = (root.at + 1) % root.names.length; if (--root.left_ > 0) { interval = 50 + 420 / (1 + root.left_ * 0.6); restart() } else root.picked = true } }
    TvText { text: "Picker wheel"; kind: "title"; anchors.horizontalCenter: parent.horizontalCenter }
    Item {
        id: ring
        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 110 }
        width: 1300; height: 690
        Repeater {
            model: root.names
            Rectangle {
                required property int index
                required property string modelData
                readonly property real angle: index / root.names.length * 2 * Math.PI - Math.PI / 2
                readonly property bool lit: index === root.at && (root.left_ > 0 || root.picked)
                width: Math.min(300, name.implicitWidth + 56); height: 76; radius: Theme.pill(height)
                x: ring.width / 2 + Math.cos(angle) * 500 - width / 2; y: ring.height / 2 + Math.sin(angle) * 300 - height / 2
                color: lit ? Theme.accent : Theme.surface
                scale: lit && root.picked ? 1.15 : 1
                TvText { id: name; anchors.centerIn: parent; width: Math.min(implicitWidth, 260); text: modelData; color: parent.lit ? Theme.accentText : Theme.text }
            }
        }
        TvText { anchors.centerIn: parent; width: 620; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; maximumLineCount: 2; text: root.picked ? root.names[root.at] || "" : root.names.length < 2 ? "Add at least two names" : root.left_ ? "…" : "Who will it be?"; kind: root.picked ? "display" : "heading"; muted: !root.picked }
    }
    Row {
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 40 }
        spacing: 24
        TvButton { id: go; focus: true; icon: "shuffle"; text: "Spin"; KeyNavigation.right: add; onActivated: root.spin() }
        TvButton { id: add; icon: "plus"; text: "Add a name"; KeyNavigation.right: drop; onActivated: if (!root.left_ && root.names.length < 16) App.edit("Add a name", "", {minLength: 1, maxLength: 24, done: "Add", capitalise: true}, n => { root.picked = false; App.set("wheel", root.names.concat([n])) }) }
        TvButton { id: drop; icon: "minus"; text: "Remove one"; onActivated: if (!root.left_) App.choose("Remove which one?", root.names.concat(["All of them"]), -1, (i, o) => { if (!o) return; root.picked = false; root.at = 0; App.set("wheel", i === root.names.length ? [] : root.names.filter((n, k) => k !== i)) }) }
    }
}
