import QtQuick
import TV.System

// Wikipedia's picture of the day, asked for once a day while `active`. `picture` is empty until there is one.
// `credit` names the author and the licence, which the licences require to be shown.
Item {
    id: root
    property bool active: false
    property string picture: ""
    property string title: ""
    property string credit: ""
    property bool failed: false
    property string _day: ""
    readonly property string today: Qt.formatDate(Clock.now, "yyyy-MM-dd")
    // Tests point this at a stand-in.
    readonly property string api: (Application.arguments.find(a => a.startsWith("--picture-api=")) || "=https://en.wikipedia.org").replace(/^[^=]*=/, "")
    onActiveChanged: if (active) refresh()
    onTodayChanged: if (active) refresh()
    Component.onCompleted: if (active) refresh()
    Timer { interval: 600000; repeat: true; running: root.active && root._day !== root.today; onTriggered: root.refresh() }

    function refresh() { if (_day !== today) _ask(today, 1) }
    function _ask(day, more) {
        const asked = today, x = new XMLHttpRequest()
        x.onreadystatechange = () => {
            if (x.readyState !== XMLHttpRequest.DONE) return
            let found = null
            try { if (x.status === 200) found = _best(JSON.parse(x.responseText)) } catch (e) { console.warn("picture of the day: " + e) }
            if (found) { title = found.title; credit = found.credit; picture = found.url; _day = asked; failed = false }
            else if (x.status === 200 && more > 0) _ask(Qt.formatDate(new Date(Clock.now.getTime() - 86400000), "yyyy-MM-dd"), more - 1)   // a day without one
            else failed = true
        }
        x.open("GET", api + "/w/api.php?action=query&format=json&formatversion=2&generator=images&gimlimit=20&titles=Template:POTD/" + day
               + "&prop=imageinfo&iiprop=url|size|mime|extmetadata&iiurlwidth=1920&iiextmetadatafilter=Artist|LicenseShortName|ObjectName")
        x.send()
    }
    // The page also shows small icons; the picture is the largest one.
    function _best(r) {
        let best = null
        for (const p of r.query && r.query.pages || []) {
            const i = (p.imageinfo || [])[0]
            if (!i || !/^image\/(jpeg|png|webp|tiff|svg)/.test(i.mime || "") || i.width < 1000) continue
            if (!best || i.width * i.height > best.size) best = {size: i.width * i.height, i: i, title: p.title}
        }
        if (!best) return null
        const m = best.i.extmetadata || {}, plain = k => String(m[k] && m[k].value || "").replace(/<[^>]*>/g, "").replace(/&amp;/g, "&").replace(/&quot;/g, '"').replace(/&#0?39;/g, "'").replace(/\s+/g, " ").trim().slice(0, 90)
        return {url: best.i.thumburl || best.i.url, title: plain("ObjectName") || best.title.replace(/^File:/, "").replace(/\.\w+$/, ""),
                credit: [plain("Artist"), plain("LicenseShortName"), "Wikipedia"].filter(Boolean).join(", ")}
    }
}
