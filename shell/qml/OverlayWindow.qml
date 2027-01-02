import QtQuick
import org.kde.layershell as LayerShell
import TV.System
import TV.UI

// One full-screen layer above apps, holding quick settings, search or the power menu. Exists only while in use.
Item {
    id: root
    property string name: ""
    property string shownName: ""       // stays while the layer fades out
    signal profilesRequested()
    signal pictureOff()
    signal screenshot()

    function show(which) { shownName = which; name = which }
    function hide() { name = "" }

    Loader {
        active: root.name !== "" || lingering.running
        sourceComponent: TvWindow {
            id: window
            title: "TV overlay"
            color: "transparent"
            LayerShell.Window.scope: "tvos-overlay"
            LayerShell.Window.layer: LayerShell.Window.LayerOverlay
            LayerShell.Window.anchors: LayerShell.Window.AnchorTop | LayerShell.Window.AnchorBottom | LayerShell.Window.AnchorLeft | LayerShell.Window.AnchorRight
            LayerShell.Window.exclusionZone: -1
            LayerShell.Window.keyboardInteractivity: LayerShell.Window.KeyboardInteractivityExclusive
            Item {
                anchors.fill: parent
                focus: true
                opacity: 0
                Component.onCompleted: opacity = Qt.binding(() => root.name !== "" ? 1 : 0)
                Behavior on opacity { NumberAnimation { duration: Theme.normal } }
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: -400
                    color: root.shownName === "search" ? Theme.bg : Theme.scrim
                    MouseArea { anchors.fill: parent; hoverEnabled: true; onClicked: root.hide() }
                }
                Loader {
                    anchors.fill: parent
                    focus: true
                    sourceComponent: root.shownName === "search" ? searchView : root.shownName === "power" ? powerView : root.shownName === "forecast" ? forecast : root.shownName === "whats-new" ? news : quickView
                    onLoaded: item.forceActiveFocus()
                }
                Keys.onPressed: event => {
                    event.accepted = true
                    if (event.key === Qt.Key_Back && !event.isAutoRepeat) root.hide()
                }
            }
        }
    }
    Timer { id: lingering; interval: Theme.normal + 40 }
    onNameChanged: if (name === "") lingering.restart()

    Component { id: searchView; SearchView { onDone: root.hide() } }
    Component { id: forecast; ForecastView { onDone: root.hide() } }
    Component { id: news; WhatsNew { onDone: root.hide() } }
    Component { id: powerView; PowerView { onDone: root.hide() } }
    Component { id: quickView; QuickSettings { onPictureOff: root.pictureOff(); onScreenshot: root.screenshot(); onDone: root.hide(); onPower: root.show("power"); onProfiles: root.profilesRequested() } }
}
