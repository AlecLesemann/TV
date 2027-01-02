pragma Singleton
import QtQuick
import TV.System

// Every colour, size and duration in the interface comes from here. The viewer picks a design in Settings; "aurora" is
// the original one and the default. Each other design names only what it does differently.
QtObject {
    id: t
    // Viewer preferences
    readonly property real textScale: Number(Settings.values["accessibility.text_scale"]) || 1
    readonly property bool highContrast: Settings.values["accessibility.high_contrast"] === true
    readonly property bool reduceMotion: Settings.values["accessibility.reduce_motion"] === true

    // --- Designs ----------------------------------------------------------------------------------------------
    // Ink background, white focus, one warm accent used only for progress and "on" states.
    readonly property var aurora: ({
        name: "Aurora", about: "The original", light: false,
        bg: "#0a0d14", bgRaised: "#141925", surface: "#1affffff", surfaceStrong: "#2effffff", line: "#1fffffff",
        text: "#f3f5fa", textMuted: "#b9c0d0", textDim: "#8790a5",
        focusFill: "#ffffff", focusText: "#0a0d14", focusTextMuted: "#4a5266",
        accent: "#ff9a5a", danger: "#ff6b6b", focusDanger: "#b3202a", good: "#5fd6a2", scrim: "#b8060810",
        glow: "#24407a", own: 0, corners: "round", highlight: "filled", letters: "manrope"
    })
    readonly property var designs: ({
        aurora: aurora,
        midnight: Object.assign({}, aurora, {
            name: "Midnight", about: "Pure black, cool blue", bg: "#000000", bgRaised: "#0c1018", textMuted: "#aab6cc", textDim: "#7686a3",
            surface: "#16a8c8ff", surfaceStrong: "#2ca8c8ff", accent: "#5aa9ff", focusFill: "#d6e8ff", focusText: "#04101f", focusTextMuted: "#3c5170",
            glow: "#0d2b55", own: 0.65, scrim: "#c8000000"}),
        daylight: Object.assign({}, aurora, {
            name: "Daylight", about: "Light and clear", light: true, bg: "#eef1f6", bgRaised: "#ffffff",
            surface: "#14101c33", surfaceStrong: "#26101c33", line: "#26101c33",
            text: "#131a28", textMuted: "#414c62", textDim: "#5b6780", focusFill: "#1b2a4a", focusText: "#ffffff", focusTextMuted: "#c3cde0",
            accent: "#d9541e", danger: "#b3202a", focusDanger: "#ff9c9c", good: "#14804f", scrim: "#c8dfe5ee", glow: "#6f9be0", own: 0.4}),
        cinema: Object.assign({}, aurora, {
            name: "Cinema", about: "Black and gold", bg: "#080706", bgRaised: "#171310", surface: "#1ae8cf9a", surfaceStrong: "#30e8cf9a", line: "#2ee8cf9a",
            text: "#f6efe0", textMuted: "#cbbfa5", textDim: "#9a8e76", focusFill: "#e2b857", focusText: "#171003", focusTextMuted: "#55431a",
            focusDanger: "#8d1016", accent: "#e2b857", glow: "#4a2a12", own: 0.65, corners: "square", scrim: "#c4060403"}),
        neon: Object.assign({}, aurora, {
            name: "Neon", about: "Violet and pink, glowing", bg: "#0c0618", bgRaised: "#1a0f30", surface: "#1ac79bff", surfaceStrong: "#33c79bff", line: "#40c79bff",
            text: "#f7f0ff", textMuted: "#cdb9ec", textDim: "#9d87c4", focusFill: "#ff5fc4", focusText: "#22001a", focusTextMuted: "#5c0f45",
            accent: "#ff5fc4", good: "#4df0d0", glow: "#5a1f9c", own: 0.65, highlight: "glow", scrim: "#c00c0618"}),
        retro: Object.assign({}, aurora, {
            name: "Retro", about: "Warm, with typewriter letters", bg: "#1d120b", bgRaised: "#2c1c12", surface: "#1affdcae", surfaceStrong: "#30ffdcae", line: "#33ffdcae",
            text: "#fbe9cf", textMuted: "#dcc19c", textDim: "#ad9170", focusFill: "#f6d9a8", focusText: "#2a180b", focusTextMuted: "#6b4a2a",
            accent: "#f08a3c", danger: "#ff7a5c", focusDanger: "#9c2412", good: "#a5c36a", glow: "#7a3d16", own: 0.65, corners: "soft", letters: "typewriter", scrim: "#c0130b06"}),
        forest: Object.assign({}, aurora, {
            name: "Forest", about: "Calm greens", bg: "#08120d", bgRaised: "#11211a", surface: "#1abfe8cf", surfaceStrong: "#30bfe8cf", line: "#2ebfe8cf",
            text: "#eef6ee", textMuted: "#b6ccbb", textDim: "#84a08c", focusFill: "#dff3df", focusText: "#0a1b11", focusTextMuted: "#3c5a47",
            accent: "#9bd36a", glow: "#1d5a3a", own: 0.65, scrim: "#c0050c08"})
    })
    readonly property var designIds: ["aurora", "midnight", "daylight", "cinema", "neon", "retro", "forest"]

    // The player draws over pictures, where a light design's dark letters would vanish. It sets this.
    property bool overPictures: false
    // An app with a look of its own can set this to a design's id; the viewer's choices then do not apply to it.
    property string forced: ""
    readonly property string daytime: designs[Settings.values["look.design"]] ? Settings.values["look.design"] : "aurora"
    readonly property string evening: designs[Settings.values["look.night_design"]] ? Settings.values["look.night_design"] : daytime
    readonly property bool night: within(Clock.hour, Settings.values["look.night_from"], Settings.values["look.night_until"])
    readonly property string design: designs[forced] ? forced : night ? evening : daytime
    readonly property var d: overPictures && designs[design].light ? aurora : designs[design]
    readonly property bool light: !highContrast && d.light
    // Whether an hour lies in a span that may cross midnight.
    function within(hour, from, until) { return from <= until ? hour >= from && hour < until : hour >= from || hour < until }
    function own(key, auto) { const v = Settings.values[key]; return !forced && v && v !== "auto" ? v : auto }

    // --- Colour -----------------------------------------------------------------------------------------------
    readonly property color bg: highContrast ? "#000000" : d.bg
    readonly property color bgRaised: highContrast ? "#000000" : d.bgRaised
    readonly property color surface: highContrast ? "#1f1f1f" : d.surface
    readonly property color surfaceStrong: highContrast ? "#333333" : d.surfaceStrong
    readonly property color line: highContrast ? "#ffffff" : d.line
    readonly property color text: highContrast ? "#ffffff" : d.text
    readonly property color textMuted: highContrast ? "#ffffff" : d.textMuted
    readonly property color textDim: highContrast ? "#e0e0e0" : d.textDim
    readonly property color track: alpha(text, 0.35)             // the empty part of a progress line, and resting dots
    readonly property color focusTrack: alpha(focusText, 0.2)    // the same on a focused line
    readonly property color accent: own("look.accent", d.accent)
    readonly property color accentText: luminance(accent) > 0.35 ? "#1c0f06" : "#ffffff"
    readonly property color danger: d.danger
    readonly property color focusDanger: filled ? d.focusDanger : d.danger
    readonly property color good: d.good
    readonly property color scrim: highContrast ? "#d8000000" : d.scrim
    readonly property color veil: alpha(bg, 0.95)                // hides the page behind a PIN or a sign-in
    function mood(tint) { return d.own ? blend(tint, glow, d.own) : tint }     // a page's own light, in the design's mood
    readonly property color glow: d.glow                         // the light in the background when a page names none

    // --- Focus ------------------------------------------------------------------------------------------------
    // "filled" turns the focused control solid; "outline" draws a line around it; "glow" adds light to the line.
    readonly property string highlight: highContrast ? "filled" : own("look.highlight", d.highlight)
    readonly property bool filled: highlight === "filled"
    readonly property color ringColor: filled ? (highContrast ? "#ffffff" : d.focusFill) : highlight === "glow" ? accent : text
    readonly property color focusFill: filled ? (highContrast ? "#ffffff" : d.focusFill) : blend(bgRaised, text, 0.1)
    readonly property color focusText: filled ? (highContrast ? "#0a0d14" : d.focusText) : text
    readonly property color focusTextMuted: filled ? (highContrast ? "#4a5266" : d.focusTextMuted) : textMuted
    readonly property int focusBorder: filled ? 0 : ring

    // --- Type: nothing smaller than caption -------------------------------------------------------------------
    readonly property string font: ({inter: "Inter", serif: "Noto Serif", typewriter: "Courier Prime"})[own("look.letters", d.letters)] || "Manrope"
    readonly property int display: Math.round(80 * textScale)
    readonly property int title: Math.round(52 * textScale)
    readonly property int heading: Math.round(34 * textScale)
    readonly property int body: Math.round(28 * textScale)
    readonly property int caption: Math.round(24 * textScale)

    // --- Space, on an 8 px grid. marginX and marginY keep content inside the 5% overscan area -----------------
    readonly property int marginX: 96
    readonly property int marginY: 54
    readonly property int gap: 24
    readonly property int gapSmall: 12
    readonly property int gapLarge: 48

    readonly property string corners: own("look.corners", d.corners)
    readonly property int radius: corners === "round" ? 16 : corners === "soft" ? 10 : 2
    readonly property int radiusLarge: corners === "round" ? 28 : corners === "soft" ? 18 : 2
    function pill(height) { return corners === "round" ? height / 2 : corners === "soft" ? Math.min(14, height / 2) : 2 }
    readonly property int ring: highContrast ? 6 : 4
    readonly property real focusScale: 1.07
    readonly property int tile: ({small: 220, large: 340})[Settings.values["look.tiles"]] || 268   // width of an app tile

    // --- Motion -----------------------------------------------------------------------------------------------
    readonly property int fast: reduceMotion ? 0 : 130
    readonly property int normal: reduceMotion ? 0 : 240
    readonly property int slow: reduceMotion ? 0 : 600
    readonly property int easing: Easing.OutCubic

    function alpha(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }
    function blend(a, b, part) { return Qt.rgba(a.r + (b.r - a.r) * part, a.g + (b.g - a.g) * part, a.b + (b.b - a.b) * part, 1) }
    function luminance(c) { return 0.2126 * c.r * c.r + 0.7152 * c.g * c.g + 0.0722 * c.b * c.b }
    // A stable colour for things that have none of their own.
    function colorFor(text) {
        let h = 0
        for (let i = 0; i < text.length; i++)
            h = (h * 31 + text.charCodeAt(i)) % 3600
        return Qt.hsla(h / 3600, 0.5, 0.42, 1)
    }
}
