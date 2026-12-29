import QtQuick

// Centred icon, sentence and optional button for an empty or failed screen.
FocusScope {
    id: root
    property string icon: "tray"
    property string title
    property string message
    property string action
    signal activated()
    implicitWidth: 900
    implicitHeight: column.implicitHeight
    Column {
        id: column
        width: parent.width
        spacing: 20
        Icon { name: root.icon; size: 104; color: Theme.textDim; anchors.horizontalCenter: parent.horizontalCenter }
        TvText { text: root.title; kind: "heading"; anchors.horizontalCenter: parent.horizontalCenter }
        TvText {
            width: parent.width
            text: root.message
            muted: true
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
        }
        TvButton {
            focus: true
            visible: root.action !== ""
            text: root.action
            anchors.horizontalCenter: parent.horizontalCenter
            onActivated: root.activated()
        }
    }
}
