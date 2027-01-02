pragma Singleton
import QtQuick
import TV.UI
import TV.YouTube

// The two looks of this app. `tv` is laid out like YouTube's own app for TVs; the other is this TV's own design.
// YouTube's logo is not used.
QtObject {
    id: root
    property bool tv: Store.read("look").style !== "aurora"
    // YouTube's look is dark and has its own colours, so the design chosen for the TV applies to the other look only.
    property Binding _design: Binding { target: Theme; property: "forced"; value: root.tv ? "aurora" : "" }
    property Connections _profile: Connections { target: Store; function onProfileChanged() { root.tv = Store.read("look").style !== "aurora" } }
    function choose(on) { tv = on; Store.write("look", on ? {style: "youtube"} : {style: "aurora"}) }

    readonly property string font: tv ? "Roboto" : Theme.font
    readonly property color bg: Theme.highContrast ? "#000000" : "#0f0f0f"
    readonly property color text: Theme.highContrast ? "#ffffff" : "#f1f1f1"
    readonly property color dim: Theme.highContrast ? "#e0e0e0" : "#aaaaaa"
    readonly property color chip: Theme.highContrast ? "#333333" : "#272727"
    readonly property color red: "#ff0033"
    readonly property int rail: tv ? 136 : 128       // closed
    readonly property int left: tv ? 104 : 96        // where rows begin, inside a page
    readonly property int tile: tv ? 480 : 384
    readonly property int channel: tv ? 220 : 200
    readonly property real captions: tv ? Theme.body * 2.5 + Theme.caption * 1.5 + 12 : Theme.caption * 2.6 + 20
}
