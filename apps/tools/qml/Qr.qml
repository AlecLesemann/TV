import QtQuick
import TV.UI

// Text as a code to scan with a phone.
Rectangle {
    id: root
    property string text
    property var rows: []
    onTextChanged: { rows = []; if (text) App.qr(text, r => rows = r) }
    width: 360; height: width
    radius: Theme.radius
    color: "#ffffff"
    visible: rows.length > 0
    Item {
        readonly property int cell: root.rows.length ? Math.floor((root.width - 40) / root.rows.length) : 1
        id: code
        // One bar for each run of dark squares: [column, row, length].
        readonly property var bars: {
            const all = []
            for (let y = 0; y < root.rows.length; y++)
                for (let x = 0, r = root.rows[y]; x < r.length; x++) {
                    const from = x
                    while (r[x] === "1") x++
                    if (x > from) all.push([from, y, x - from])
                }
            return all
        }
        anchors.centerIn: parent
        width: cell * root.rows.length; height: width
        Repeater {
            model: code.bars
            Rectangle { required property var modelData; x: modelData[0] * code.cell; y: modelData[1] * code.cell; width: modelData[2] * code.cell; height: code.cell; color: "#000000" }
        }
    }
}
