import QtQuick
import TV.UI

// A video, channel or playlist in the TV look: the title below in up to two lines, the length at the bottom right, and a
// white frame around what is chosen. Same use as TubeCard.
Focusable {
    id: root
    property var item: null
    readonly property bool round: !!item && item.kind === "channel"
    property string shape: round ? "square" : "wide"
    property string subtitle: !item ? "" : item.kind === "video" ? [item.live || !item.views ? "" : Tube.count(item.views) + " views", item.live || !item.published ? "" : Tube.ago(item.published)].filter(Boolean).join(" • ") : round ? "" : Tube.caption(item)
    readonly property real artHeight: round ? Math.min(width, Look.channel * 1.2) : width * 9 / 16
    readonly property real progress: item && item.kind === "video" ? Tube.progress(item) : 0
    hasMenu: !!item && item.kind === "video"
    implicitWidth: round ? Look.channel : Look.tile
    implicitHeight: artHeight + Look.captions
    z: focused ? 1 : 0
    Accessible.name: item ? item.title + (subtitle ? ", " + subtitle : "") : ""

    Item {
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.round ? root.artHeight : parent.width; height: root.artHeight
        scale: root.pressed ? 0.98 : root.focused ? 1.04 : 1
        Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.easing } }
        Rectangle {
            anchors { fill: parent; margins: -8 }
            visible: root.focused
            radius: root.round ? width / 2 : 24
            color: "transparent"
            border { width: Theme.ring + 1; color: "#ffffff" }
        }
        Rectangle {
            anchors.fill: parent
            visible: !picture.ready
            radius: root.round ? width / 2 : 16
            color: Look.chip
            Icon { anchors.centerIn: parent; size: 72; filled: true; color: Look.dim; name: !root.item ? "play" : root.item.kind === "more" ? "arrow-right" : root.round ? "user" : root.item.kind === "playlist" ? "playlist" : "play" }
        }
        RoundedImage { id: picture; anchors.fill: parent; radius: root.round ? width / 2 : 16; source: root.item ? root.item.image || "" : "" }
        // How much is in it: the length of a video, or the number of videos in a playlist.
        Rectangle {
            readonly property bool live: !!root.item && root.item.live === true
            visible: label.text !== ""
            anchors { right: parent.right; bottom: parent.bottom; margins: 12; bottomMargin: root.progress > 0 ? 20 : 12 }
            width: label.implicitWidth + 16; height: label.implicitHeight + 6; radius: 6
            color: live ? "#cc0000" : "#cc000000"
            TvText { id: label; anchors.centerIn: parent; kind: "caption"; font.family: Look.font; font.weight: Font.Medium; color: "#ffffff"
                text: !root.item || root.item.kind !== "video" ? "" : root.item.live ? "LIVE" : root.item.seconds ? Tube.clock(root.item.seconds) : "" }
        }
        Rectangle {
            visible: root.progress > 0
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 12; rightMargin: 12; bottomMargin: 6 }
            height: 6; radius: 3
            color: "#99ffffff"
            Rectangle { width: parent.width * Math.min(1, root.progress); height: parent.height; radius: 3; color: Look.red }
        }
    }
    Column {
        y: root.artHeight + 16
        width: parent.width
        spacing: 4
        TvText {
            width: parent.width
            text: root.item ? root.item.title : ""
            font.family: Look.font; font.weight: Font.Medium
            color: Look.text
            wrapMode: root.round ? Text.NoWrap : Text.Wrap; maximumLineCount: root.round ? 1 : 2; lineHeight: 1.05
            horizontalAlignment: root.round ? Text.AlignHCenter : Text.AlignLeft
        }
        TvText { width: parent.width; visible: text !== ""; kind: "caption"; font.family: Look.font; font.weight: Font.Normal; color: Look.dim
            text: root.item && root.item.kind === "video" ? [root.item.channel, root.subtitle].filter(Boolean).join(" • ") : root.subtitle }
    }
}
