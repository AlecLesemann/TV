import QtQuick
import TV.System
import TV.UI

// The large clock of the "Big clock" home layout.
Item {
    implicitWidth: words.implicitWidth
    implicitHeight: words.implicitHeight + 72
    Column {
        id: words
        TvText { text: Clock.time; font.pixelSize: 230 * Math.sqrt(Theme.textScale); font.weight: Font.Bold; font.letterSpacing: -8; lineHeight: 0.95 }
        TvText { x: 8; text: Clock.date; kind: "title"; muted: true; font.weight: Font.Medium }
    }
}
