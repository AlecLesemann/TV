import QtQuick
import TV.UI
import TV.SettingsApp

// Shows the code for one new phone. Leaving the page makes it worthless.
SettingsPage {
    id: page
    title: "Connect a phone"
    property var offer: null
    property string problem: ""
    function start() {
        problem = ""
        App.remote.json("StartPairing", [], (o, e) => {
            offer = e ? null : o
            if (e) problem = e.message || "The phone remote isn't running. Try again in a moment."
            else expiry.restart()
        })
    }
    Component.onCompleted: start()
    Component.onDestruction: App.remote.call("StopPairing")
    Timer { id: expiry; interval: (page.offer ? page.offer.seconds : 300) * 1000; onTriggered: { page.offer = null; page.problem = "The code has expired." } }
    Connections {
        target: App.remote
        function onSignalReceived(name) { if (name === "Paired" && App.stack) App.stack.pop() }
    }

    Item {
        width: parent.width
        height: page.offer ? 480 : 120
        Rectangle {
            id: plate
            x: 28
            visible: page.offer !== null
            width: 420; height: 420
            radius: Theme.radius
            color: "#ffffff"
            Item {
                id: code
                readonly property var rows: page.offer ? page.offer.qr : []
                readonly property int cell: rows.length ? Math.floor((plate.width - 48) / rows.length) : 1
                // One bar for each run of dark squares: [column, row, length].
                readonly property var bars: {
                    const all = []
                    for (let y = 0; y < rows.length; y++)
                        for (let x = 0, r = rows[y]; x < r.length; x++) {
                            const from = x
                            while (r[x] === "1") x++
                            if (x > from) all.push([from, y, x - from])
                        }
                    return all
                }
                anchors.centerIn: parent
                width: cell * rows.length
                height: width
                Repeater {
                    model: code.bars
                    Rectangle {
                        required property var modelData
                        x: modelData[0] * code.cell; y: modelData[1] * code.cell
                        width: modelData[2] * code.cell; height: code.cell
                        color: "#000000"
                        antialiasing: false
                    }
                }
            }
        }
        Column {
            visible: page.offer !== null
            anchors { left: plate.right; leftMargin: 48; right: parent.right; rightMargin: 28; verticalCenter: plate.verticalCenter }
            spacing: 14
            TvText { width: parent.width; text: "Scan this with your phone's camera"; kind: "heading"; wrapMode: Text.WordWrap }
            TvText { width: parent.width; text: "The phone has to be on the same network as the TV."; muted: true; wrapMode: Text.WordWrap }
            Item { width: 1; height: 10 }
            TvText { width: parent.width; text: "Or open this address on it and type the code:"; muted: true; wrapMode: Text.WordWrap }
            TvText { text: page.offer ? page.offer.url : "" }
            TvText { width: parent.width; text: page.offer ? page.offer.code.match(/.{4}/g).join(" ") : ""; kind: "heading"; wrapMode: Text.WordWrap }
        }
        TvText { visible: !page.offer; x: 28; width: parent.width - 56; anchors.verticalCenter: parent.verticalCenter; text: page.problem || "One moment…"; wrapMode: Text.WordWrap }
    }
    Line { icon: "arrow-clockwise"; kind: "plain"; title: "New code"; onActivated: page.start() }
    Heading { note: true; text: "The code works for one phone, for five minutes. Only show it to people who may control this TV." }
}
