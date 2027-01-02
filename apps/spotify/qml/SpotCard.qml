import QtQuick
import TV.UI

// Spotify asks for its artwork uncovered and with corners of at most 8 px.
Card {
    property var item: null
    shape: "square"
    corner: 8
    title: item ? item.title : ""
    subtitle: item ? item.subtitle : ""
    image: item ? item.image : ""
    icon: !item ? "music-notes" : ({artist: "user", playlist: "playlist", liked: "heart", show: "microphone", episode: "microphone", album: "vinyl-record"})[item.kind] || "music-note"
    hasMenu: !!item
}
