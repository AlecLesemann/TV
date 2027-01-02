import QtQuick
import TV.UI

// A series or film as a poster, or {kind: "find"}, which leads to the service's own search.
Card {
    id: root
    property var item: null
    shape: "poster"
    title: item ? item.title : ""
    subtitle: item ? Titles.caption(item) : ""
    image: item ? item.image || "" : ""
    icon: item && item.kind === "find" ? "magnifying-glass" : item && item.kind === "film" ? "film-slate" : "television"
    hasMenu: !!item && item.kind !== "find"
}
