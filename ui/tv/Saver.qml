import QtQuick
import TV.System

// The picture of a screensaver, drawn for a 1920 by 1080 area and scaled to whatever it gets. Settings uses it for previews.
// It is always dark, whatever the design, so that a room is not lit up by a TV nobody watches.
Item {
    id: root
    property string style: "clock"
    property bool moving: true
    property var photos: []                       // library items, for "photos"
    property int tick: 0                          // counts up every 20 seconds
    property bool preview: false                  // small, so every clock is shown in the middle
    readonly property var mixed: ["lights", "mountains", "stars", "ocean", "snow", "bubbles", "fire", "letters"]
    readonly property string now: style === "mix" ? mixed[Math.floor(tick / 9) % mixed.length] : style   // three minutes each
    // Styles that show the time themselves, and those that are only a clock on black.
    readonly property bool ownClock: ["flip", "hands", "words"].indexOf(now) >= 0
    readonly property bool plain: now === "clock"
    readonly property var styles: [["clock", "Clock"], ["photos", "My photos"], ["art", "Moving light"], ["lights", "Northern lights"], ["stars", "Flying through stars"],
        ["mountains", "Mountains"], ["ocean", "Ocean"], ["snow", "Snowfall"], ["fire", "Fireplace"], ["letters", "Falling letters"], ["logo", "Bouncing logo"],
        ["flip", "Flip clock"], ["hands", "Clock with hands"], ["words", "Time in words"], ["bubbles", "Bubbles"], ["potd", "Picture of the day"], ["mix", "A mix"]]
    readonly property color ink: "#f3f5fa"
    readonly property color soft: "#b9c0d0"
    // Where the time stands, moved now and then so that nothing burns in.
    readonly property var drift: preview ? [0, 0] : [[0, 0], [-0.10, 0.07], [0.09, -0.06], [0.06, 0.09], [-0.08, -0.08]][tick % 5]
    clip: true

    Rectangle { anchors.fill: parent; color: "#000000" }
    Item {
        width: 1920
        height: Math.round(1920 * root.height / Math.max(1, root.width)) || 1080
        scale: root.width / 1920
        transformOrigin: Item.TopLeft
        Loader {
            id: stage
            anchors.fill: parent
            readonly property var drawn: ({photos: photo, art: art, letters: letters, logo: logo, flip: flip, hands: hands, words: words, bubbles: bubbles, potd: potd})
            sourceComponent: root.plain ? null : drawn[root.now] || scene
        }
        TvText { visible: root.preview && root.plain; anchors.centerIn: parent; text: Clock.time; font.pixelSize: 330; font.weight: Font.Bold; color: root.ink }
    }

    Component {
        id: scene
        Scene {
            scene: root.now === "stars" ? "flight" : root.now
            moving: root.moving
            // Chosen so that a TV without a graphics chip needs no more than about one processor core.
            detail: root.preview ? 0.25 : root.now === "mountains" ? 0.5 : 0.36
            rate: root.now === "mountains" ? 4 : root.now === "lights" ? 8 : 10
            hour: Clock.hour + Clock.now.getMinutes() / 60
            time: 40
        }
    }
    Component { id: art; Backdrop { anchors.margins: -300; tint: ["#24407a", "#5a2f6e", "#1f5a5e", "#7a4524", "#2d3f8f", "#6e2f45"][root.tick % 6] } }
    Component {
        id: photo
        Item {
            Image {
                anchors.fill: parent
                asynchronous: true
                fillMode: root.preview ? Image.PreserveAspectCrop : Image.PreserveAspectFit
                sourceSize: root.preview ? Qt.size(480, 270) : Qt.size(3840, 2160)
                source: root.photos.length ? (p => p.backdrop || p.poster || "")(root.photos[root.tick % root.photos.length]) : ""
                opacity: status === Image.Ready ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 1200 } }
            }
            Icon { anchors.centerIn: parent; visible: !root.photos.length; name: "images"; size: 420; color: root.soft }
        }
    }
    Component {
        id: potd
        Item {
            PictureOfDay { id: day; active: !root.preview }
            Image {
                anchors.fill: parent
                asynchronous: true
                fillMode: Image.PreserveAspectFit
                source: day.picture
                opacity: status === Image.Ready ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 1200 } }
            }
            Icon { anchors.centerIn: parent; visible: !day.picture; name: "globe"; size: root.preview ? 420 : 160; color: root.soft }
            Rectangle {
                visible: day.picture !== ""
                anchors { right: parent.right; bottom: parent.bottom; rightMargin: Theme.marginX; bottomMargin: Theme.marginY }
                width: credit.width + 32; height: credit.height + 16; radius: 10
                color: "#99000000"
                TvText { id: credit; anchors.centerIn: parent; width: Math.min(implicitWidth, 1000); kind: "caption"; color: root.soft; text: day.title + "  ·  " + day.credit }
            }
        }
    }
    Component {
        id: letters
        Item {
            id: rain
            readonly property int size: 30
            Grid {
                id: sheet
                columns: 8
                visible: false
                width: 8 * 44; height: 8 * 48
                Repeater {
                    model: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ΔΘΛΞΠΣΦΨΩБДЖЗИЛЦЧШЭЮЯ+*/<>=#".split("").slice(0, 64)
                    Text { required property string modelData; width: 44; height: 48; text: modelData; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter; font.pixelSize: 38; font.bold: true; color: "white" }
                }
            }
            ShaderEffect {
                anchors.fill: parent
                property var glyphs: ShaderEffectSource { sourceItem: sheet; live: false; textureSize: Qt.size(352, 384) }
                property real time: 30
                property size cells: root.preview ? Qt.size(24, 13) : Qt.size(Math.round(width / 32), Math.round(height / 36))
                property color tint: "#1fd07a"
                fragmentShader: "qrc:/qt/qml/TV/UI/shaders/letters.frag.qsb"
                Timer { running: root.moving; repeat: true; interval: 100; onTriggered: parent.time = (parent.time + 0.1) % 3600 }
            }
        }
    }
    Component {
        id: bubbles
        ShaderEffect {
            property real time: 60
            readonly property real aspect: width / Math.max(1, height)
            fragmentShader: "qrc:/qt/qml/TV/UI/shaders/bubbles.frag.qsb"
            layer.enabled: true
            layer.smooth: true
            layer.textureSize: root.preview ? Qt.size(480, 270) : Qt.size(700, 394)
            layer.effect: ShaderEffect { property var source; blending: false }
            Timer { running: root.moving; repeat: true; interval: 100; onTriggered: parent.time = (parent.time + 0.1) % 36000 }
        }
    }
    Component {
        id: logo
        Item {
            id: field
            readonly property var hues: ["#ff9a5a", "#5aa9ff", "#8fd16a", "#ff6fb5", "#ffc94a", "#a78bfa", "#4fd1c5", "#ff6b6b"]
            property int hue: 0
            property real dx: 5
            property real dy: 3.7
            Column {
                id: mark
                x: 620; y: 360
                spacing: -10
                scale: root.preview ? 2 : 1
                Icon { name: "television-simple"; size: 190; filled: true; color: field.hues[field.hue]; anchors.horizontalCenter: parent.horizontalCenter }
                TvText { text: "SmartTV OS"; font.pixelSize: 54; font.weight: Font.ExtraBold; color: field.hues[field.hue]; anchors.horizontalCenter: parent.horizontalCenter }
            }
            Timer {
                running: root.moving
                repeat: true
                interval: 50
                onTriggered: {
                    let hit = false
                    mark.x += field.dx; mark.y += field.dy
                    if (mark.x < 0 && field.dx < 0 || mark.x + mark.width > field.width && field.dx > 0) { field.dx = -field.dx; hit = true }
                    if (mark.y < 0 && field.dy < 0 || mark.y + mark.height > field.height && field.dy > 0) { field.dy = -field.dy; hit = true }
                    if (hit) field.hue = (field.hue + 1) % field.hues.length
                }
            }
        }
    }

    // --- Clocks ---------------------------------------------------------------------------------------------------
    component Drifting: Item {
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: root.drift[0] * 1920
        anchors.verticalCenterOffset: root.drift[1] * 1080
        Behavior on anchors.horizontalCenterOffset { NumberAnimation { duration: 4000; easing.type: Easing.InOutSine } }
        Behavior on anchors.verticalCenterOffset { NumberAnimation { duration: 4000; easing.type: Easing.InOutSine } }
    }
    component Flap: Item {                        // the upper or lower half of a card
        property string value
        property bool upper: true
        width: 400; height: 250
        clip: true
        Rectangle { width: 400; height: 500; y: parent.upper ? 0 : -250; radius: 36; color: parent.upper ? "#1d2230" : "#232939" }
        TvText { width: 400; height: 500; y: parent.upper ? 0 : -250; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter; text: parent.value; font.pixelSize: 330; font.weight: Font.Bold; font.letterSpacing: -10; lineHeight: 1; color: root.ink; elide: Text.ElideNone }
    }
    component Card: Item {
        id: card
        property string value
        property string shown: value
        property string before: value
        width: 400; height: 506
        onValueChanged: { if (Theme.reduceMotion || !root.moving) { shown = before = value } else { before = shown; shown = value; turn.restart() } }
        Flap { value: card.shown }
        Flap { value: turn.running ? card.before : card.shown; upper: false; y: 256 }
        Flap { value: card.before; visible: fall.angle < 90 && turn.running; transform: Rotation { id: fall; origin.x: 200; origin.y: 250; axis { x: 1; y: 0; z: 0 } angle: 0 } }
        Flap { value: card.shown; upper: false; y: 256; visible: fall.angle >= 90 && turn.running; transform: Rotation { id: land; origin.x: 200; origin.y: 0; axis { x: 1; y: 0; z: 0 } angle: -90 } }
        SequentialAnimation {
            id: turn
            PropertyAction { target: land; property: "angle"; value: 90 }
            NumberAnimation { target: fall; property: "angle"; from: 0; to: 90; duration: 260; easing.type: Easing.InQuad }
            NumberAnimation { target: land; property: "angle"; from: 90; to: 0; duration: 320; easing.type: Easing.OutBounce }
            PropertyAction { target: fall; property: "angle"; value: 0 }
        }
    }
    Component {
        id: flip
        Item {
            Drifting {
                width: 860; height: 506
                readonly property var parts: Clock.time.replace(/\s*[AP]M$/i, "").split(":")
                Card { value: parent.parts[0] }
                Card { x: 460; value: parent.parts[1] || "" }
                TvText { visible: !Clock.h24; anchors { top: parent.bottom; topMargin: 24; right: parent.right } text: Clock.hour < 12 ? "AM" : "PM"; kind: "heading"; color: root.soft }
                TvText { anchors { top: parent.bottom; topMargin: 24; left: parent.left } text: Clock.date; kind: "heading"; color: root.soft }
            }
        }
    }
    Component {
        id: hands
        Item {
            Drifting {
                id: dial
                width: 760; height: 760
                property real seconds: 0
                readonly property real minutes: Number(Clock.minute) + seconds / 60
                readonly property real hours: Clock.hour % 12 + minutes / 60
                Timer { running: true; repeat: true; interval: 1000; triggeredOnStart: true; onTriggered: dial.seconds = new Date().getSeconds() }
                Rectangle { anchors.fill: parent; radius: width / 2; color: "#0d1119"; border.width: 6; border.color: "#2a3142" }
                Repeater {
                    model: 60
                    Item {
                        required property int index
                        anchors.centerIn: parent
                        height: 700
                        rotation: index * 6
                        Rectangle { anchors { top: parent.top; horizontalCenter: parent.horizontalCenter } width: index % 5 ? 4 : 10; height: index % 5 ? 14 : 44; radius: 2; color: index % 5 ? "#4a5266" : root.ink; antialiasing: true }
                    }
                }
                component Hand: Item {
                    property real part: 0
                    property real reach: 200
                    property real thick: 10
                    property color tone: root.ink
                    anchors.centerIn: parent
                    rotation: part * 360
                    Rectangle { x: -parent.thick / 2; y: -parent.reach; width: parent.thick; height: parent.reach + 50; radius: parent.thick / 2; color: parent.tone; antialiasing: true }
                }
                Hand { part: dial.hours / 12; reach: 190; thick: 20 }
                Hand { part: dial.minutes / 60; reach: 290; thick: 14 }
                Hand { part: dial.seconds / 60; reach: 320; thick: 5; tone: Theme.accent }
                Rectangle { anchors.centerIn: parent; width: 30; height: 30; radius: 15; color: Theme.accent }
            }
        }
    }
    Component {
        id: words
        Item {
            Drifting {
                width: 1300; height: text.height
                TvText {
                    id: text
                    width: parent.width
                    readonly property var numbers: ["twelve", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven"]
                    text: {
                        const m = Math.round(Clock.minute / 5) * 5, h = Clock.hour + (m > 30 ? 1 : 0), name = numbers[h % 12]
                        if (m === 0 || m === 60) return "It’s " + (h % 24 === 0 ? "midnight" : h % 24 === 12 ? "noon" : name + " o’clock")
                        const part = {5: "five", 10: "ten", 15: "a quarter", 20: "twenty", 25: "twenty-five", 30: "half"}[m > 30 ? 60 - m : m]
                        return "It’s " + part + (m > 30 ? " to " : " past ") + name
                    }
                    font.pixelSize: root.preview ? 230 : 150
                    font.weight: Font.Bold
                    font.letterSpacing: -4
                    color: root.ink
                    wrapMode: Text.WordWrap
                    elide: Text.ElideNone
                }
            }
        }
    }
}
