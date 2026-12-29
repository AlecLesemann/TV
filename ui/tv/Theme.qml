pragma Singleton
import QtQuick
import TV.System

// Every colour, size and duration in the interface comes from here.
QtObject {
    id: t
    // Viewer preferences
    readonly property real textScale: Number(Settings.values["accessibility.text_scale"]) || 1
    readonly property bool highContrast: Settings.values["accessibility.high_contrast"] === true
    readonly property bool reduceMotion: Settings.values["accessibility.reduce_motion"] === true

    // Colour: ink background, white focus, one warm accent used only for progress and "on" states.
    readonly property color bg: highContrast ? "#000000" : "#0a0d14"
    readonly property color bgRaised: highContrast ? "#000000" : "#141925"
    readonly property color surface: highContrast ? "#1f1f1f" : "#1affffff"
    readonly property color surfaceStrong: highContrast ? "#333333" : "#2effffff"
    readonly property color line: highContrast ? "#ffffff" : "#1fffffff"
    readonly property color text: highContrast ? "#ffffff" : "#f3f5fa"
    readonly property color textMuted: highContrast ? "#ffffff" : "#b9c0d0"
    readonly property color textDim: highContrast ? "#e0e0e0" : "#8790a5"
    readonly property color focusFill: "#ffffff"
    readonly property color focusText: "#0a0d14"
    readonly property color focusTextMuted: "#4a5266"
    readonly property color accent: "#ff9a5a"
    readonly property color accentText: "#1c0f06"
    readonly property color danger: "#ff6b6b"
    readonly property color good: "#5fd6a2"
    readonly property color scrim: "#b8060810"

    // Type: Manrope. Nothing smaller than caption.
    readonly property string font: "Manrope"
    readonly property int display: Math.round(80 * textScale)
    readonly property int title: Math.round(52 * textScale)
    readonly property int heading: Math.round(34 * textScale)
    readonly property int body: Math.round(28 * textScale)
    readonly property int caption: Math.round(24 * textScale)

    // Space, on an 8 px grid. marginX and marginY keep content inside the 5% overscan area.
    readonly property int marginX: 96
    readonly property int marginY: 54
    readonly property int gap: 24
    readonly property int gapSmall: 12
    readonly property int gapLarge: 48

    readonly property int radius: 16
    readonly property int radiusLarge: 28
    readonly property int ring: highContrast ? 6 : 4
    readonly property real focusScale: 1.07

    // Motion
    readonly property int fast: reduceMotion ? 0 : 130
    readonly property int normal: reduceMotion ? 0 : 240
    readonly property int slow: reduceMotion ? 0 : 600
    readonly property int easing: Easing.OutCubic

    function alpha(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }
    // A stable colour for things that have none of their own.
    function colorFor(text) {
        let h = 0
        for (let i = 0; i < text.length; i++)
            h = (h * 31 + text.charCodeAt(i)) % 3600
        return Qt.hsla(h / 3600, 0.5, 0.42, 1)
    }
}
