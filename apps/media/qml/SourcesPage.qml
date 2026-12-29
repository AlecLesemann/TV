import QtQuick
import TV.UI

// Where media comes from: drives, network folders and servers.
FocusScope {
    id: root
    property bool busy: false
    property string busyText

    Backdrop { anchors.fill: parent; dimming: 0.5 }
    TvText { x: Theme.marginX; y: Theme.marginY; kind: "title"; text: "Places" }
    TvText { x: Theme.marginX; y: Theme.marginY + 76; muted: true; text: "USB drives appear here by themselves when you plug them in." }

    readonly property var rows: Library.sources.concat([{kind: "add"}])
    ListView {
        id: list
        x: Theme.marginX - 20; y: 210
        width: 1200; height: parent.height - y - Theme.marginY
        focus: true
        model: root.rows.length
        spacing: 10
        clip: true
        keyNavigationEnabled: true
        delegate: SettingRow {
            required property int index
            readonly property var entry: root.rows[index] || ({})
            readonly property bool add: entry.kind === "add"
            width: list.width
            title: add ? "Add a place" : entry.name || ""
            description: add ? "Network folder, Plex, Jellyfin or another media server" : entry.kind === "local" ? "" : Library.kindName(entry.kind)
            icon: add ? "plus" : Library.sourceIcon(entry.kind)
            value: add ? "" : entry.scanning ? "Looking for media" : entry.available ? "" : "Not connected"
            busy: entry.scanning === true
            onActiveFocusChanged: if (activeFocus) list.currentIndex = index
            onActivated: add ? root.addPlace() : root.manage(entry)
        }
    }

    // ---- one place ----
    Dialog { id: menu; onChosen: (i, o) => { if (o.run) o.run() } }
    function manage(s) {
        const o = []
        if (/^(local|usb|smb|nfs)$/.test(s.kind)) o.push({text: "Look for new media", icon: "arrows-clockwise", run: () => Library.service.call("Scan", [s.id], () => Library.loadSources())})
        else if (!s.available) o.push({text: "Try to connect again", icon: "arrows-clockwise", run: () => Library.service.call("Scan", [s.id])})
        if (s.kind === "usb") o.push({text: "Eject", icon: "eject", run: () => Library.service.call("Eject", [s.id], (r, e) => message(e ? "The drive is still in use" : "You can take the drive out now", e ? "Stop what is playing from it and try again." : ""))})
        else if (s.kind !== "local") o.push({text: "Remove", icon: "trash", danger: true, run: () => menu.ask("Remove " + s.name + "?", "Nothing is deleted there. Its history on this TV is removed.", [{text: "Remove", danger: true, run: () => Library.service.call("RemoveSource", [s.id])}, {text: "Cancel"}], 1)})
        o.push({text: "Close"})
        menu.ask(s.name, Library.kindName(s.kind), o)
    }
    function message(title, text) { menu.ask(title, text || "", ["OK"]) }

    // ---- adding ----
    TextEntry { id: entry; property var then: null; onAccepted: text => then(text.trim()) }
    function type(title, options, then) { entry.then = then; entry.edit(title, options.value || "", options) }

    function work(text, method, args, json, then) {
        busyText = text; busy = true
        wait.open()
        Library.service[json ? "json" : "call"](method, args, (r, e) => { wait.close(); busy = false; then(r, e) })
    }
    function addPlace() {
        menu.ask("Add a place", "", [
            {text: "Jellyfin", description: "Your own media server", icon: "hard-drives", run: () => find("jellyfin")},
            {text: "Plex", description: "Sign in with a code on your phone", icon: "hard-drives", run: plex},
            {text: "Network folder", description: "Shared by a Windows PC, Mac or NAS", icon: "network", run: () => find("smb")},
            {text: "NFS folder", description: "Shared by a NAS or Linux server", icon: "network", run: () => find("nfs")},
            {text: "Media server (DLNA)", description: "Many routers and NAS boxes have one", icon: "broadcast", run: () => find("dlna")}])
    }
    function find(kind) {
        work("Looking for servers", "Discover", [kind], true, (found, e) => {
            const o = (found || []).map(f => ({text: f.name, description: f.address, icon: Library.sourceIcon(kind), run: () => found_(kind, f)}))
            o.push({text: "Type an address", icon: "keyboard", run: () => type("Address", {hint: kind === "dlna" ? "http://192.168.1.20:8200/rootDesc.xml" : kind === "jellyfin" ? "192.168.1.20:8096" : "192.168.1.20", done: "Next", minLength: 3}, a => found_(kind, {address: a, name: ""}))})
            menu.ask(o.length > 1 ? "Choose a server" : "No servers found", o.length > 1 ? "" : "Check that it is switched on and on the same network, or type its address.", o)
        })
    }
    function found_(kind, f) {
        if (kind === "dlna") add({kind: kind, address: f.address, name: f.name})
        else if (kind === "jellyfin") jellyfin(f)
        else if (kind === "nfs") type("Shared folder", {hint: "/volume1/media", value: "/", done: "Connect", minLength: 2}, s => add({kind: kind, address: f.address, share: s}))
        else shares(f, "", "")
    }
    function add(source) {
        work("Connecting", "AddSource", [source], false, (id, e) => {
            if (!e) { Library.loadSources(); return }
            message(e.name === "Denied" ? "Sign-in failed" : "Could not connect", e.message)
        })
    }
    function signIn(name, then) { type("User name for " + name, {done: "Next", minLength: 1}, u => type("Password for " + u, {password: true, done: "Sign in"}, p => then(u, p))) }
    function shares(f, user, password) {
        work("Opening " + (f.name || f.address), "Shares", [f.address, user, password], true, (list, e) => {
            if (e && e.name === "Denied") {
                if (user) message("Sign-in failed", e.message)
                else signIn(f.name || f.address, (u, p) => shares(f, u, p))
                return
            }
            if (e) { message("Could not connect", e.message); return }
            const go = s => add({kind: "smb", address: f.address, share: s, user: user, password: password, name: s + (f.name ? " on " + f.name : "")})
            const o = list.map(s => ({text: s, icon: "folder", run: () => go(s)}))
            if (!user) o.push({text: "Sign in", description: "To see more folders", icon: "user", run: () => signIn(f.name || f.address, (u, p) => shares(f, u, p))})
            menu.ask(list.length ? "Choose a folder" : "No shared folders", list.length ? "" : "This server shares nothing without signing in.", o)
        })
    }
    function jellyfin(f) {
        menu.ask("Sign in to " + (f.name || "Jellyfin"), "", [
            {text: "Use a code", description: "With Quick Connect in the Jellyfin app or website", icon: "device-mobile", run: () => link("jellyfin", f.address, "In Jellyfin on your phone or computer, open your user menu, choose Quick Connect, and enter this code.")},
            {text: "Use a password", icon: "keyboard", run: () => signIn(f.name || "Jellyfin", (u, p) => add({kind: "jellyfin", address: f.address, user: u, password: p}))}])
    }
    function plex() { link("plex", "", "On your phone or computer, go to plex.tv/link, sign in, and enter this code.") }
    function link(kind, address, how) {
        work("Asking for a code", "BeginLink", [kind, address], true, (l, e) => {
            if (e) { message("No code available", e.message); return }
            code.link = l.link; code.text = l.code; code.how = how
            code.open()
        })
    }
    Connections {
        target: Library
        function onLinked(link, state, detail) {
            if (link !== code.link || !code.opened) return
            code.close()
            Library.loadSources()
            if (state === "done") root.message("Connected", "Your library is ready to browse.")
            else root.message(state === "expired" ? "The code has expired" : "Could not connect", state === "expired" ? "Ask for a new one and try again." : detail)
        }
    }

    Modal {
        id: wait
        dismissable: false
        Column { anchors.centerIn: parent; spacing: 32; Spinner { size: 96; anchors.horizontalCenter: parent.horizontalCenter } TvText { kind: "heading"; text: root.busyText } }
    }
    Modal {
        id: code
        property string link
        property string text
        property string how
        scrim: "#f2080a11"
        Column {
            anchors.centerIn: parent
            width: 1000
            spacing: 40
            TvText { width: parent.width; kind: "heading"; text: code.how; wrapMode: Text.WordWrap; horizontalAlignment: Text.AlignHCenter; maximumLineCount: 4 }
            TvText { anchors.horizontalCenter: parent.horizontalCenter; text: code.text; font.pixelSize: 150; font.weight: Font.ExtraBold; font.letterSpacing: 18; elide: Text.ElideNone }
            Row { anchors.horizontalCenter: parent.horizontalCenter; spacing: 20; Spinner { size: 36 } TvText { muted: true; text: "Waiting for you to enter it. Press Back to cancel." } }
        }
    }
}
