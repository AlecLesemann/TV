import QtQuick
import TV.UI
import "logic.js" as Logic

// Daily rates of the European Central Bank, through frankfurter.dev: free, without a key.
ListTool {
    id: page
    title: "Currencies"
    subtitle: rates ? "Rates of " + date + " from the European Central Bank. Banks and cards add their own margin." : failed ? "" : "Getting today's rates…"
    busy: !rates && !failed
    property var rates: null
    property string date
    property bool failed: false
    readonly property var names: ({AUD: "Australian dollars", BRL: "Brazilian reais", CAD: "Canadian dollars", CHF: "Swiss francs", CNY: "Chinese yuan", CZK: "Czech korunas", DKK: "Danish kroner", EUR: "Euros", GBP: "British pounds", HKD: "Hong Kong dollars",
        HUF: "Hungarian forints", IDR: "Indonesian rupiahs", ILS: "Israeli shekels", INR: "Indian rupees", ISK: "Icelandic krónur", JPY: "Japanese yen", KRW: "South Korean won", MXN: "Mexican pesos", MYR: "Malaysian ringgits", NOK: "Norwegian kroner",
        NZD: "New Zealand dollars", PHP: "Philippine pesos", PLN: "Polish zlotys", RON: "Romanian lei", SEK: "Swedish kronor", SGD: "Singapore dollars", THB: "Thai baht", TRY: "Turkish liras", USD: "US dollars", ZAR: "South African rand"})
    readonly property var chosen: App.value("currency")
    readonly property var codes: rates ? Object.keys(rates).sort((a, b) => name(a) < name(b) ? -1 : 1) : []
    function name(c) { return names[c] || c }
    function load() {
        failed = false
        App.fetch("https://api.frankfurter.dev/v1/latest?base=EUR", (text, bad) => {
            try { const r = JSON.parse(text); r.rates.EUR = 1; date = r.date; rates = r.rates } catch (e) { failed = true }
        })
    }
    function into(c) { const v = rates && rates[chosen[1]] ? chosen[0] / rates[chosen[1]] * rates[c] : NaN; return isNaN(v) ? "" : Logic.show(v, v >= 1000 && rates[c] > 50 ? 0 : 2) }
    function pick(title, at) { App.choose(title, codes.map(c => ({text: name(c), code: c})), codes.indexOf(chosen[at]), (i, o) => { if (o) App.set("currency", at === 1 ? [chosen[0], o.code, chosen[2]] : [chosen[0], chosen[1], o.code]) }) }
    Component.onCompleted: load()
    Heading { note: true; text: page.failed ? "The rates couldn't be loaded. Check the internet connection." : "" }
    Line { visible: page.failed; icon: "arrow-clockwise"; kind: "plain"; title: "Try again"; onActivated: page.load() }
    Line { icon: "pencil-simple"; title: "Amount"; value: Logic.show(page.chosen[0]); onActivated: App.edit("Amount", "", {maxLength: 14, minLength: 1}, t => { const v = Logic.calculate(t.replace(",", ".")); if (v > 0) App.set("currency", [v, page.chosen[1], page.chosen[2]]); else App.ask("That isn't an amount", "", ["OK"]) }) }
    Line { icon: "arrow-right"; title: "From"; enabled: page.rates !== null; value: page.name(page.chosen[1]); onActivated: page.pick("From", 1) }
    Line { icon: "arrow-left"; title: "To"; enabled: page.rates !== null; value: page.name(page.chosen[2]); onActivated: page.pick("To", 2) }
    Line { icon: "arrows-down-up"; kind: "plain"; title: "Turn around"; onActivated: App.set("currency", [page.chosen[0], page.chosen[2], page.chosen[1]]) }
    TvText { x: 28; height: 130; verticalAlignment: Text.AlignVCenter; visible: page.rates !== null; text: page.into(page.chosen[2]) + " " + page.chosen[2]; kind: "display"; color: Theme.accent }
    Heading { text: page.rates ? "In other currencies" : "" }
    Repeater {
        model: page.codes.filter(c => ["USD", "EUR", "GBP", "CAD", "MXN", "JPY", "AUD", "CHF", "CNY", "INR"].indexOf(c) >= 0)
        Line { required property string modelData; visible: modelData !== page.chosen[1] && modelData !== page.chosen[2]; kind: "info"; title: page.name(modelData); value: page.into(modelData) }
    }
}
