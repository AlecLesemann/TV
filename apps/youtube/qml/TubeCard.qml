import QtQuick
import TV.UI

// A video, channel or playlist. {more: function} is a "See all" tile.
Card {
    id: root
    property var item: null
    shape: item && item.kind === "channel" ? "square" : "wide"
    title: item ? item.title : ""
    subtitle: item ? Tube.caption(item) : ""
    image: item ? item.image || "" : ""
    icon: !item ? "monitor-play" : item.kind === "more" ? "arrow-right" : item.kind === "channel" ? "user" : item.kind === "playlist" ? "playlist" : "monitor-play"
    badge: !item || item.kind !== "video" ? "" : item.live ? "Live" : item.seconds ? Tube.clock(item.seconds) : ""
    progress: item && item.kind === "video" ? Tube.progress(item) : 0
    hasMenu: !!item && item.kind === "video"
}
