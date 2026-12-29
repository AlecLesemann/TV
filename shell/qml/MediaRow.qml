import QtQuick
import TV.System
import TV.UI

ContentRow {
    id: root
    signal here(var item)
    property bool present: count > 0      // not `visible`, which is also false while the page is hidden
    visible: present
    width: parent ? parent.width : 0
    height: present ? implicitHeight + Theme.gapLarge : 0
    itemHeight: 216 + 20 + Theme.caption * 2.6
    onActiveFocusChanged: if (activeFocus && currentItem) here(currentItem.modelData)
    delegate: Card {
        required property int index
        required property var modelData
        title: modelData.title
        readonly property real part: modelData.duration_ms ? (modelData.position_ms || 0) / modelData.duration_ms : 0
        subtitle: part > 0 && part < 0.95
                  ? Clock.duration(modelData.duration_ms - modelData.position_ms) + " left" : modelData.subtitle || ""
        image: modelData.backdrop || modelData.poster || ""
        icon: Tv.mediaIcon(modelData)
        progress: part < 0.95 ? part : 0
        onActivated: Tv.openMedia(modelData)
        onFocusedChanged: if (focused) root.here(modelData)
    }
}
