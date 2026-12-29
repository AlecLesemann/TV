import QtQuick

// A message with up to a few buttons, or a list of choices.
//   Dialog { id: d; onChosen: (index, option) => ... }
//   d.ask("Remove Netflix?", "Its sign-in is deleted too.", [{text: "Remove", danger: true}, {text: "Cancel"}])
//   d.choose("Resolution", ["1080p", "4K"], currentIndex)      // a scrolling list with a check mark
Modal {
    id: root
    property string title
    property string message
    property var options: []
    property int current: -1
    property bool listStyle: false
    signal chosen(int index, var option)

    function _show(t, m, o, c, asList) {
        title = t; message = m || ""; current = c; listStyle = asList
        options = (o || []).map(x => typeof x === "string" ? {text: x} : x)
        list.currentIndex = Math.max(0, c)
        open()
        list.positionViewAtIndex(list.currentIndex, ListView.Center)
        list.forceActiveFocus()
    }
    function ask(title, message, options, initial) { _show(title, message, options, initial || 0, false) }
    function choose(title, options, current, message) { _show(title, message, options, current === undefined ? -1 : current, true) }

    Rectangle {
        anchors.centerIn: parent
        width: 860
        height: body.height + 96
        radius: Theme.radiusLarge
        color: Theme.bgRaised
        border.width: Theme.highContrast ? 3 : 1
        border.color: Theme.line
        scale: root.opened ? 1 : 0.96
        Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Theme.easing } }
        MouseArea { anchors.fill: parent }
        Column {
            id: body
            x: 48; y: 48
            width: parent.width - 96
            spacing: 20
            TvText { width: parent.width; text: root.title; kind: "heading"; wrapMode: Text.WordWrap; maximumLineCount: 3 }
            TvText {
                width: parent.width
                visible: text !== ""
                text: root.message
                font.weight: Font.Medium
                muted: true
                wrapMode: Text.WordWrap
                maximumLineCount: 14
                lineHeight: 1.25
            }
            Item { width: 1; height: 8 }
            ListView {
                id: list
                width: parent.width
                height: Math.min(contentHeight, 560)
                focus: true
                clip: contentHeight > height
                model: root.options
                spacing: 8
                keyNavigationEnabled: true
                boundsBehavior: Flickable.StopAtBounds
                highlightMoveDuration: Theme.fast
                delegate: SettingRow {
                    required property int index
                    required property var modelData
                    width: list.width
                    kind: "plain"
                    title: modelData.text
                    description: modelData.description || ""
                    icon: root.listStyle && index === root.current ? "check" : modelData.icon || ""
                    danger: modelData.danger === true
                    enabled: modelData.enabled !== false
                    onActiveFocusChanged: if (activeFocus) list.currentIndex = index
                    onActivated: {
                        const i = index, o = modelData
                        root.close()
                        root.chosen(i, o)
                    }
                    Rectangle {
                        anchors.fill: parent
                        z: -1
                        radius: Theme.radius
                        color: Theme.surface
                    }
                }
            }
        }
    }
}
