import QtQuick
import TV.System
import TV.UI

// Left and Right change the month, Up and Down the year, OK comes back to today.
FocusScope {
    id: root
    property int year: Clock.now.getFullYear()
    property int month: Clock.now.getMonth()
    readonly property date first: new Date(year, month, 1)
    readonly property int days: new Date(year, month + 1, 0).getDate()
    readonly property var marks: {
        const all = {}, put = (d, text) => { const k = d.getFullYear() + "-" + d.getMonth() + "-" + d.getDate(); all[k] = (all[k] ? all[k] + ", " : "") + text }
        for (const r of Rings.of("reminder")) put(new Date(r.at), r.name)
        const e = Settings.values["home.countdown"] || []
        if (e.length > 1) { const p = e[1].split("-").map(Number); put(new Date(e[2] ? year : p[0], p[1] - 1, p[2]), e[0]) }
        return all
    }
    function turn(by) { const d = new Date(year, month + by, 1); year = d.getFullYear(); month = d.getMonth() }
    focus: true
    Accessible.name: head.text
    Keys.onLeftPressed: turn(-1)
    Keys.onRightPressed: turn(1)
    Keys.onUpPressed: turn(-12)
    Keys.onDownPressed: turn(12)
    Keys.onPressed: event => { if (event.key === Qt.Key_Return) { event.accepted = true; year = Clock.now.getFullYear(); month = Clock.now.getMonth() } }
    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: 40
        Icon { name: "caret-left"; size: 44; color: Theme.textDim; anchors.verticalCenter: parent.verticalCenter; MouseArea { anchors.fill: parent; onClicked: root.turn(-1) } }
        TvText { id: head; width: 620; horizontalAlignment: Text.AlignHCenter; text: Qt.locale("en_US").standaloneMonthName(root.month) + " " + root.year; kind: "title" }
        Icon { name: "caret-right"; size: 44; color: Theme.textDim; anchors.verticalCenter: parent.verticalCenter; MouseArea { anchors.fill: parent; onClicked: root.turn(1) } }
    }
    Grid {
        id: grid
        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 110 }
        columns: 7
        spacing: 10
        Repeater { model: 7; TvText { required property int index; width: 196; horizontalAlignment: Text.AlignHCenter; text: Qt.locale("en_US").dayName(index, Locale.ShortFormat); kind: "caption"; dim: true } }
        Repeater { model: root.first.getDay(); Item { width: 196; height: 122 } }
        Repeater {
            model: root.days
            Rectangle {
                required property int index
                readonly property bool today: index + 1 === Clock.now.getDate() && root.month === Clock.now.getMonth() && root.year === Clock.now.getFullYear()
                readonly property string mark: root.marks[root.year + "-" + root.month + "-" + (index + 1)] || ""
                width: 196; height: 122
                radius: Theme.radius
                color: today ? Theme.accent : Theme.surface
                TvText { x: 16; y: 10; text: parent.index + 1; kind: "heading"; color: parent.today ? Theme.accentText : Theme.text }
                TvText { x: 16; anchors { bottom: parent.bottom; bottomMargin: 12 } width: parent.width - 32; text: parent.mark; kind: "caption"; color: parent.today ? Theme.accentText : Theme.accent }
            }
        }
    }
}
