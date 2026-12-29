import QtQuick

// A profile's picture: its avatar icon (a Phosphor name) on its colour, or its initial.
Rectangle {
    id: root
    property var profile: ({})
    property int size: 64
    width: size
    height: size
    radius: size / 2
    readonly property color tint: profile && profile.color ? profile.color : Theme.colorFor(profile && profile.name || "")
    gradient: Gradient {
        GradientStop { position: 0; color: Qt.lighter(root.tint, 1.2) }
        GradientStop { position: 1; color: Qt.darker(root.tint, 1.3) }
    }
    Icon {
        id: picture
        visible: text !== ""
        anchors.centerIn: parent
        name: root.profile && root.profile.avatar || ""
        filled: true
        size: root.size * 0.58
        color: "#ffffff"
    }
    TvText {
        visible: picture.text === ""
        anchors.centerIn: parent
        text: (root.profile && root.profile.name || "?").charAt(0).toUpperCase()
        font.pixelSize: root.size * 0.46
        font.weight: Font.Bold
        color: "#ffffff"
    }
}
