import QtQuick
import TV.UI
import "logic.js" as Logic

ListTool {
    id: page
    title: word || "Dictionary"
    subtitle: word ? "From Wiktionary" : "What does a word mean?"
    property string word
    property var parts: []
    property string problem
    function look(w) {
        word = w; parts = []; problem = ""; busy = true
        App.fetch("https://en.wiktionary.org/api/rest_v1/page/definition/" + encodeURIComponent(w.replace(/ /g, "_")), (text, bad, status) => {
            if (w !== word) return
            try { parts = Logic.meanings(JSON.parse(text)) } catch (e) {}
            // Words are filed in lower case, names with a capital.
            if (!parts.length && w !== w.toLowerCase()) { look(w.toLowerCase()); return }
            busy = false
            if (!parts.length) problem = status === 404 || !bad ? "That word isn't in the dictionary. Check the spelling." : "The dictionary didn't answer. Check the internet connection."
        })
    }
    Line { icon: "magnifying-glass"; title: page.word ? "Another word" : "Look up a word"; onActivated: App.edit("Which word?", "", {minLength: 1, maxLength: 50, done: "Look up"}, t => page.look(t.trim())) }
    Heading { note: true; text: page.problem }
    Repeater {
        model: page.parts
        Line { required property var modelData; kind: "info"; title: modelData.part; description: modelData.lines.map((l, i) => i + 1 + ". " + l).join("\n") }
    }
}
