import QtQuick

// A tool that is a list: the page of Settings, in the middle of the screen.
FocusScope {
    id: root
    default property alias lines: inner.lines
    property alias title: inner.title
    property alias subtitle: inner.subtitle
    property alias busy: inner.busy
    SettingsPage { id: inner; width: Math.min(1300, parent.width); height: parent.height; anchors.horizontalCenter: parent.horizontalCenter; focus: true }
}
