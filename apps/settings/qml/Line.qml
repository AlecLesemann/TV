import QtQuick
import TV.UI

// A SettingRow as wide as the page, optionally with a picture in the place of its icon.
SettingRow {
    id: root
    property string picture: ""
    width: parent ? parent.width : implicitWidth
    icon: picture ? " " : ""
    Image {
        visible: root.picture !== ""
        x: 24
        anchors.verticalCenter: parent.verticalCenter
        width: 48; height: 48
        source: root.picture ? "file://" + root.picture : ""
        sourceSize: Qt.size(96, 96)
        asynchronous: true
        fillMode: Image.PreserveAspectFit
    }
}
