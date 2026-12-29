import QtQuick
import TV.UI

Card {
    id: root
    property var item: null
    title: item ? item.title : ""
    subtitle: item ? Library.caption(item) : ""
    image: item ? (shape === "wide" && item.kind !== "photo" && item.backdrop ? item.backdrop : item.poster || "") : ""
    icon: item ? Library.icon(item) : "film-strip"
    progress: item ? Library.progress(item) : 0
    badge: item && item.watched && item.kind !== "track" ? "Watched" : ""
    hasMenu: !!item
}
