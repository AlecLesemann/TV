import QtQuick
import "icons.js" as Icons

// A Phosphor icon by name, for example Icon { name: "magnifying-glass"; size: 40 }.
Text {
    property string name
    property int size: 36
    property bool filled: false
    text: Icons.map[name] ? String.fromCodePoint(Icons.map[name]) : ""
    color: Theme.text
    font.family: filled ? "Phosphor-Fill" : "Phosphor-Bold"
    font.pixelSize: size
    width: size
    height: size
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
    textFormat: Text.PlainText
    onNameChanged: if (name && !Icons.map[name]) console.warn("Unknown icon", name)
}
