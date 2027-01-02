import QtQuick
import TV.System
import TV.UI
import "logic.js" as Logic

// Headlines from the feeds that news sites publish for this purpose.
ListTool {
    id: page
    title: "News"
    property var found: ({})
    property int waiting: 0
    readonly property var feeds: App.value("news")
    readonly property var all: [].concat(...feeds.map(f => (found[f[1]] || []).map(x => Object.assign({from: f[0]}, x)))).sort((a, b) => b.at - a.at).slice(0, 50)
    readonly property var known: [["BBC News", "https://feeds.bbci.co.uk/news/rss.xml"], ["BBC World", "https://feeds.bbci.co.uk/news/world/rss.xml"], ["BBC Sport", "https://feeds.bbci.co.uk/sport/rss.xml"], ["BBC Technology", "https://feeds.bbci.co.uk/news/technology/rss.xml"],
        ["CBC News", "https://www.cbc.ca/webfeed/rss/rss-topstories"], ["CBC British Columbia", "https://www.cbc.ca/webfeed/rss/rss-canada-britishcolumbia"], ["NPR", "https://feeds.npr.org/1001/rss.xml"], ["The Guardian", "https://www.theguardian.com/world/rss"], ["DW", "https://rss.dw.com/rdf/rss-en-all"], ["NASA", "https://www.nasa.gov/feed/"], ["Ars Technica", "https://feeds.arstechnica.com/arstechnica/index"]]
    busy: waiting > 0
    function ago(at) { const m = Math.round((Clock.now.getTime() - at) / 60000); return !at ? "" : m < 1 ? "now" : m < 60 ? m + " min ago" : m < 1440 ? Math.floor(m / 60) + " h ago" : App.day(at) }
    function load() {
        for (const f of feeds) {
            if (found[f[1]]) continue
            waiting++
            App.fetch(f[1], text => { waiting--; const n = Object.assign({}, found); n[f[1]] = Logic.feed(text); found = n })
        }
    }
    function sites() {
        const rest = known.filter(k => !feeds.some(f => f[1] === k[1]))
        App.choose("Your sites", feeds.map(f => ({text: "Remove " + f[0], drop: f})).concat(rest.map(k => ({text: "Add " + k[0], add: k}))).concat([{text: "Another site's feed…", other: true}]), -1, (i, o) => {
            if (!o) return
            if (o.drop) App.set("news", feeds.filter(f => f[1] !== o.drop[1]))
            else if (o.add) App.set("news", feeds.concat([o.add]))
            else App.edit("Address of an RSS feed", "https://", {minLength: 12, maxLength: 300, done: "Add"}, url => App.fetch(url.trim(), text => {
                if (!Logic.feed(text).length) { App.ask("No headlines found there", "The address has to be that of an RSS or Atom feed, not the site itself.", ["OK"]); return }
                App.set("news", feeds.concat([[url.replace(/^https?:\/\/(www\.|feeds?\.|rss\.)?/, "").split("/")[0], url.trim()]]))
            }))
        })
    }
    onFeedsChanged: Qt.callLater(load)
    Component.onCompleted: load()
    Component { id: story; StoryPage {} }
    Line { icon: "rss"; title: "Your sites"; value: page.feeds.map(f => f[0]).join(", "); onActivated: page.sites() }
    Line { icon: "arrow-clockwise"; kind: "plain"; title: "Load again"; onActivated: { page.found = {}; page.load() } }
    Heading { note: true; text: page.waiting || page.all.length ? "" : page.feeds.length ? "Nothing arrived. Check the internet connection, or the site's address." : "Choose a site first." }
    Repeater {
        model: page.all
        Line { required property var modelData; title: modelData.title; description: modelData.from + (modelData.at ? "  ·  " + page.ago(modelData.at) : ""); onActivated: App.stack.push(story, {story: modelData}) }
    }
}
