import QtQuick

// Text in one of the theme's sizes: display, title, heading, body or caption.
Text {
    property string kind: "body"
    property bool muted: false
    property bool dim: false
    color: dim ? Theme.textDim : muted ? Theme.textMuted : Theme.text
    font.family: Theme.font
    font.pixelSize: Theme[kind] || Theme.body
    font.weight: kind === "display" ? Font.ExtraBold : kind === "title" ? Font.Bold
               : kind === "heading" ? Font.Bold : kind === "body" ? Font.DemiBold : Font.Medium
    font.letterSpacing: kind === "display" ? -2 : kind === "title" ? -1 : 0
    lineHeight: kind === "display" ? 0.95 : 1.1
    elide: Text.ElideRight
    textFormat: Text.PlainText
}
