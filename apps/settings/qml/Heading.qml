import QtQuick
import TV.UI

// Title above a group of lines, or a note below one when `note` is set.
Item {
    id: root
    property string text
    property bool note: false
    width: parent ? parent.width : 0
    visible: text !== ""
    height: words.implicitHeight + (note ? 24 : 40)
    TvText {
        id: words
        x: 28
        width: parent.width - 56
        anchors.bottom: parent.bottom
        anchors.bottomMargin: root.note ? 12 : 8
        text: root.text
        kind: "caption"
        dim: !root.note
        muted: root.note
        font.weight: root.note ? Font.Medium : Font.Bold
        wrapMode: Text.WordWrap
    }
}
