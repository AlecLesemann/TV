import QtQuick
import TV.UI

FocusScope {
    id: root
    property var story: ({})
    focus: true
    Accessible.name: story.title || ""
    Column {
        anchors { left: parent.left; leftMargin: 120; verticalCenter: parent.verticalCenter }
        width: parent.width - 240 - (code.visible ? 460 : 0)
        spacing: 32
        TvText { text: root.story.from || ""; muted: true }
        TvText { width: parent.width; text: root.story.title || ""; kind: "title"; wrapMode: Text.Wrap; maximumLineCount: 4 }
        TvText { width: parent.width; text: root.story.text || ""; wrapMode: Text.Wrap; maximumLineCount: 12; lineHeight: 1.35; font.weight: Font.Medium }
    }
    Qr { id: code; text: root.story.link || ""; anchors { right: parent.right; rightMargin: 120; verticalCenter: parent.verticalCenter } }
    TvText { visible: code.visible; anchors { horizontalCenter: code.horizontalCenter; top: code.bottom; topMargin: 20 } text: "Read it on your phone"; kind: "caption"; muted: true }
}
