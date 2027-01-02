import QtQuick
import TV.UI

// Pictures to choose from, in rows. It puts one line per row into the page, so Up and Down walk through them as usual.
//   options  [{id, name}], current: the chosen id, picture: a Component that gets `option`
Repeater {
    id: root
    property var options: []
    property string current: ""
    property Component picture
    property int columns: 3
    property int column: 0                 // kept when moving between rows
    signal chosen(string id)
    model: Math.ceil(options.length / columns)
    FocusScope {
        id: line
        required property int index
        readonly property var cells: root.options.slice(index * root.columns, (index + 1) * root.columns)
        width: parent ? parent.width : 0
        height: tile.height + 30
        readonly property int across: root ? root.columns : 1
        readonly property real cellWidth: (width - 2 * 20 - (across - 1) * 24) / across
        activeFocusOnTab: true
        Item { id: tile; height: line.cellWidth * 9 / 16 + 20 + Theme.caption * 1.4 }
        Repeater {
            id: items
            model: line.cells.length
            Focusable {
                id: cell
                required property int index
                readonly property var option: line.cells[index] || ({})
                readonly property bool on: option.id === root.current
                x: 20 + index * (line.cellWidth + 24)
                y: 12
                width: line.cellWidth
                height: tile.height
                focus: index === Math.min(root.column, line.cells.length - 1)
                Accessible.name: (option.name || "") + (on ? ", chosen" : "")
                onFocusedChanged: if (focused) root.column = index
                Keys.onLeftPressed: event => { if (index > 0) items.itemAt(index - 1).forceActiveFocus(); else event.accepted = false }
                Keys.onRightPressed: if (index < line.cells.length - 1) items.itemAt(index + 1).forceActiveFocus()
                onActivated: root.chosen(option.id)
                Item {
                    width: parent.width
                    height: width * 9 / 16
                    scale: cell.focused ? 1.03 : 1
                    Behavior on scale { NumberAnimation { duration: Theme.fast } }
                    FocusRing { shown: cell.focused }
                    Rectangle { anchors.fill: parent; color: Theme.bgRaised }
                    Loader { anchors.fill: parent; clip: true; sourceComponent: root.picture; onLoaded: item.option = Qt.binding(() => cell.option) }
                    Rectangle { anchors.fill: parent; color: "transparent"; border.width: 1; border.color: Theme.line }
                    Rectangle {
                        visible: cell.on
                        anchors { right: parent.right; top: parent.top; margins: 10 }
                        width: 40; height: 40; radius: Theme.pill(40)
                        color: Theme.accent
                        Icon { anchors.centerIn: parent; name: "check"; size: 24; color: Theme.accentText }
                    }
                }
                TvText {
                    anchors { bottom: parent.bottom; left: parent.left; right: parent.right }
                    text: cell.option.name || ""
                    kind: "caption"
                    horizontalAlignment: Text.AlignHCenter
                    font.weight: Font.Bold
                    color: cell.focused ? Theme.text : Theme.textMuted
                }
            }
        }
    }
}
