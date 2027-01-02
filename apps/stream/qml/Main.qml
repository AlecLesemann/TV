import QtQuick
import TV.System
import TV.UI

// Started as `tvos-stream SERVICE`, with nothing or with {"url": an address of the service, such as its search page}.
// Titles play in the service's own web player: the hidden app `<service>-web`.
TvWindow {
    id: root
    readonly property var me: Titles.me
    title: me.name
    property var _then: null               // what to do once Chrome is there, or the viewer has read how it works
    property string opening                // the title on its way

    PageStack {
        id: stack
        anchors.fill: parent
        focus: true
        property Item sections: null
        initial: Component { Sections { app: root; Component.onCompleted: stack.sections = this } }
        onExitRequested: root.exit()
    }
    Component { id: detail; DetailPage { app: root } }

    // ---- Opening things ----

    function open(item) { if (item.kind === "find") go(item.url, item.text); else stack.push(detail, {item: item}) }
    // Where a title plays. Not every address is known: then the service's own search, or its front page.
    function address(item) {
        const u = item.url ? me.direct(item.url) : ""
        return u ? {url: u, direct: true} : {url: me.search ? me.search(item.title) : me.home, direct: false}
    }
    function watch(item) {
        const a = address(item)
        const run = () => { Titles.remember(item); go(a.url, item.title) }
        if (a.direct || me.search) run()
        else ask("Look for “" + item.title + "”", me.name + " opens on its front page. Choose its search there and type the title.", [{text: "Open " + me.name, icon: "play", run: run}, {text: "Cancel", run: () => {}}])
    }
    function openSite(url) { go(url, me.name) }
    function go(url, name) {
        if (Titles.told) { launch(url, name); return }
        ask(me.name + " plays in its own player", "Watching needs " + me.needs + ". Sign in there once and it is remembered.\n\nBack returns to this app. If the remote can't reach something, press Menu for a pointer.",
            [{text: "Continue", icon: "play", run: () => { Titles.setTold(); launch(url, name) }}, {text: "Cancel", run: () => {}}])
    }
    function launch(url, name) {
        opening = name
        patience.restart()
        apps.call("Launch", [me.web, {url: url}], (r, e) => {
            if (!e) return
            opening = ""
            if (e.name === "NotSupported") { _then = () => launch(url, name); offerBrowser() }
            else ask(me.name + " did not open", e.message, [{text: "OK", run: () => {}}])
        })
    }
    Timer { id: patience; interval: 20000; onTriggered: root.opening = "" }
    function menu(item) {
        const o = [{text: address(item).direct ? "Watch" : "Find on " + me.name, icon: "play", run: () => watch(item)}, {text: Titles.isSaved(item) ? "Remove from saved" : "Save on this TV", icon: Titles.isSaved(item) ? "minus" : "plus", run: () => Titles.toggleSaved(item)}]
        if (Titles.opened.some(i => i.id === item.id)) o.push({text: "Remove from “Recently opened”", icon: "trash", run: () => Titles.forget(item)})
        ask(item.title, Titles.caption(item), o)
    }
    // From the TV's own search: an address with the words.
    function openOptions(o) {
        const m = /[?&](?:q|phrase|term)=([^&#]*)/.exec(o.url || "")
        if (m) { while (stack.depth > 1) stack.pop(); stack.sections.show("search", decodeURIComponent(m[1].replace(/\+/g, " "))) }
        else if (o.url) openSite(o.url)
    }
    function exit() { if (Titles.ready) Titles.keepSeries(); apps.call("Close", [me.web], () => Qt.quit()); quitAnyway.start() }
    Timer { id: quitAnyway; interval: 1500; onTriggered: Qt.quit() }

    function askKey() { entry.edit("TMDB API key", "", {hint: "32 letters and digits", done: "Save", minLength: 32, maxLength: 32}) }
    TextEntry {
        id: entry
        onAccepted: text => Titles.setKey(text.trim(), p => root.ask(p ? "The key was not saved" : "Films are on their way", p || "They appear under Films, in all four streaming apps.", [{text: "OK", run: () => {}}]))
    }

    // ---- The browser ----

    property int installing: -1
    function offerBrowser() {
        apps.json("Get", ["chrome"], (c, e) => {
            const terms = c && c.terms || {name: "its terms", url: ""}
            ask(me.name + " needs Google Chrome", "Its player runs in it. It is downloaded from Google. By installing it you accept the " + terms.name + ".\n" + terms.url, [
                {text: "Accept and install", icon: "download-simple", run: () => { installing = 0; apps.call("Install", ["chrome"], (r, e) => { if (e) noBrowser(e.message) }) }}, {text: "Not now", run: () => {}}])
        })
    }
    function noBrowser(why) { installing = -1; ask("Chrome could not be installed", why || "Check the internet connection.", [{text: "OK", run: () => {}}]) }

    function ask(title, text, options) { dialog.ask(title, text, options) }
    Dialog { id: dialog; onChosen: (i, o) => o.run() }
    Rectangle {
        visible: root.installing >= 0 || root.opening !== ""
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: Theme.marginY }
        width: note.width + 64; height: 80; radius: Theme.pill(80)
        color: Theme.bgRaised
        border { width: 1; color: Theme.line }
        TvText { id: note; anchors.centerIn: parent; width: Math.min(implicitWidth, 1200); text: root.installing >= 0 ? "Installing Google Chrome, " + root.installing + "%" : "Opening " + root.opening }
    }

    DBusService {
        id: apps
        service: "Apps1"
        onSignalReceived: (name, args) => {
            if (name === "OptionsReceived" && args[0] === root.me.id) { try { root.openOptions(JSON.parse(args[1])) } catch (e) { console.warn("options:", e) } }
            else if (name === "ForegroundChanged") root.opening = ""
            else if (name === "StateChanged" && args[0] === root.me.web && args[1] === "crashed") { root.opening = ""; root.ask(root.me.name + " stopped", "Try again. If it keeps happening, restart the TV.", [{text: "OK", run: () => {}}]) }
            else if (name === "InstallProgress" && args[0] === "chrome" && root.installing >= 0) {
                if (args[1] < 0) root.noBrowser(args[2])
                else if (args[1] >= 100) { root.installing = -1; if (root._then) root._then(); root._then = null }
                else root.installing = args[1]
            }
        }
    }
    Component.onCompleted: {
        const at = Application.arguments.indexOf("--options")
        if (at < 0) return
        try { openOptions(JSON.parse(Application.arguments[at + 1])) } catch (e) { console.warn("--options:", e) }
    }
}
