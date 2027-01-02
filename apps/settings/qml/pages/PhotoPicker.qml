import QtQuick
import TV.UI
import TV.System
import TV.SettingsApp

// The newest photos the library knows. picked() gives a file path.
SettingsPage {
    id: page
    signal picked(string path)
    title: "Choose a photo"
    busy: !answered
    property bool answered: false
    property var photos: []
    property DBusService media: DBusService { service: "Media1"; onAvailableChanged: if (available) page.load() }
    function load() { media.json("Browse", ["cat:photos", 0, 60], (r, e) => { answered = true; if (!e && r) photos = (r.items || []).filter(i => i.kind === "photo" && i.backdrop) }) }
    Component.onCompleted: load()
    Choices {
        options: page.photos.map(p => ({id: p.backdrop, name: p.title, poster: p.poster || p.backdrop}))
        current: Settings.values["background.photo"] || ""
        picture: Component { Image { property var option: ({}); source: option.poster ? "file://" + option.poster : ""; sourceSize.width: 400; asynchronous: true; fillMode: Image.PreserveAspectCrop; clip: true } }
        onChosen: id => page.picked(id)
    }
    Heading { note: true; text: page.answered && !page.photos.length ? "No photos yet. Plug in a USB drive with photos, or put some in the TV's Photos folder." : "" }
}
