import QtQuick

// An app from Apps1.List: banner artwork when it has some, otherwise its icon on its own colour.
Focusable {
    id: root
    property var app: ({})
    property real progress: -1          // installing: 0 to 1
    property bool moving: false         // being reordered
    property bool showName: true
    readonly property bool installed: app.installed === true
    readonly property color tint: app.color ? app.color : Theme.colorFor(app.name || "")
    hasMenu: true
    implicitWidth: Theme.tile
    implicitHeight: width * 9 / 16 + (showName ? 54 : 0)
    z: focused ? 1 : 0
    Accessible.name: app.name || ""

    function url(path) { return !path ? "" : path.indexOf(":") > 0 ? path : "file://" + path }

    Item {
        width: parent.width
        height: width * 9 / 16
        scale: root.moving ? 1.12 : root.pressed ? 1.02 : root.focused ? Theme.focusScale : 1
        opacity: root.installed || root.focused ? 1 : 0.72
        Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Theme.easing } }
        FocusRing { shown: root.focused }
        Rectangle {
            id: tile
            anchors.fill: parent
            radius: Theme.radius
            visible: !banner.ready
            // Flat behind an icon: many services' logos are squares of this same colour, and shading would show their edges.
            readonly property bool flat: icon.status === Image.Ready
            gradient: Gradient {
                GradientStop { position: 0; color: tile.flat ? root.tint : Qt.lighter(root.tint, 1.12) }
                GradientStop { position: 1; color: tile.flat ? root.tint : Qt.darker(root.tint, 1.35) }
            }
        }
        RoundedImage { id: banner; anchors.fill: parent; source: root.url(root.app.banner_path) }
        Image {
            id: icon
            visible: !banner.ready && status === Image.Ready
            anchors.centerIn: parent
            // At most 60% of the height and 70% of the width, and never a small bitmap blown up until it blurs.
            readonly property size room: Qt.size(parent.width * 0.7, parent.height * 0.6)
            readonly property real pixels: Math.max(0.5, Screen.height * Screen.devicePixelRatio / 1080)
            readonly property real density: Theme.focusScale * Math.max(1, pixels)
            width: status === Image.Ready ? Math.min(room.width, implicitWidth * 1.3 / pixels) : room.width
            height: status === Image.Ready ? Math.min(room.height, implicitHeight * 1.3 / pixels) : room.height
            // Qt enlarges a bitmap to sourceSize, which would hide its real size; only an SVG gets one.
            sourceSize: /\.svgz?$/i.test(source) ? Qt.size(Math.ceil(room.width * density), Math.ceil(room.height * density)) : undefined
            mipmap: true
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            source: root.url(root.app.icon_path)
        }
        TvText {
            visible: !banner.ready && icon.status !== Image.Ready
            anchors.centerIn: parent
            width: parent.width - 32
            horizontalAlignment: Text.AlignHCenter
            text: root.app.name || ""
            kind: "heading"
            color: "#ffffff"
        }
        // Keeps nearly black tiles apart from the page.
        Rectangle { anchors.fill: parent; radius: Theme.radius; color: "transparent"; border.width: 1; border.color: Theme.light ? "#24000000" : "#24ffffff" }
        // Running and update markers
        Rectangle {
            visible: root.app.state === "running" || root.app.state === "starting"
            width: 14; height: 14; radius: 7
            color: Theme.good
            border.width: 3
            border.color: "#66000000"
            anchors { right: parent.right; top: parent.top; margins: 14 }
        }
        Rectangle {
            anchors.fill: parent
            visible: root.progress >= 0
            radius: Theme.radius
            color: "#a6060810"
            ProgressLine {
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 32 }
                value: root.progress
            }
        }
        Icon {
            visible: root.moving
            anchors { left: parent.right; leftMargin: 18; verticalCenter: parent.verticalCenter }
            name: "caret-right"; size: 32
        }
        Icon {
            visible: root.moving
            anchors { right: parent.left; rightMargin: 18; verticalCenter: parent.verticalCenter }
            name: "caret-left"; size: 32
        }
    }
    TvText {
        visible: root.showName
        anchors { bottom: parent.bottom }
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: root.app.name || ""
        kind: "caption"
        font.weight: Font.Bold
        color: root.focused ? Theme.text : Theme.textMuted
        opacity: root.focused ? 1 : 0.85
    }
}
