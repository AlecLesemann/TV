.pragma library
// The sums behind the tools. No Qt in here, so that tests can run it with node.

// "200 + 10%" adds ten per cent of 200, as pocket calculators do. Returns a number, or null when it can't be read.
function calculate(text) {
    const tokens = String(text).replace(/×/g, "*").replace(/÷/g, "/").replace(/−/g, "-").match(/\d*\.?\d+|[-+*\/%()]|\S/g) || []
    let i = 0
    function primary() {
        const t = tokens[i++]
        let v
        if (t === "(") { v = sum(); if (i < tokens.length && tokens[i++] !== ")") throw 0 }
        else if (t === "-") return {v: -primary().v}
        else if (/^[\d.]/.test(t || "")) v = Number(t)
        else throw 0
        if (isNaN(v)) throw 0
        let percent = false
        while (tokens[i] === "%") { i++; v /= 100; percent = true }
        return {v: v, percent: percent}
    }
    function product() {
        let a = primary()
        while (tokens[i] === "*" || tokens[i] === "/" || tokens[i] === "(") {
            const op = tokens[i] === "(" ? "*" : tokens[i++], b = primary()
            a = {v: op === "*" ? a.v * b.v : a.v / b.v}
        }
        return a
    }
    function sum() {
        let a = product().v
        while (tokens[i] === "+" || tokens[i] === "-") {
            const sign = tokens[i++] === "+" ? 1 : -1, b = product()
            a += sign * (b.percent ? a * b.v : b.v)
        }
        return a
    }
    try {
        const v = sum()
        return i < tokens.length || !isFinite(v) ? null : v
    } catch (e) { return null }
}
// Without the dust of binary fractions: 0.1 + 0.2 is 0.3.
function show(v, digits) {
    if (v === null || v === undefined || !isFinite(v)) return ""
    if (v !== 0 && (Math.abs(v) >= 1e12 || Math.abs(v) < 1e-6)) return Number(v.toPrecision(6)).toExponential().replace("e+", " × 10^").replace("e-", " × 10^-")
    const s = digits === undefined ? String(Number(v.toPrecision(12))) : v.toFixed(digits), p = s.split(".")
    p[0] = p[0].replace(/\B(?=(\d{3})+(?!\d))/g, ",")
    return p.join(".")
}

const units = [
    ["Length", [["millimetres", 0.001], ["centimetres", 0.01], ["metres", 1], ["kilometres", 1000], ["inches", 0.0254], ["feet", 0.3048], ["yards", 0.9144], ["miles", 1609.344]]],
    ["Weight", [["grams", 1], ["kilograms", 1000], ["tonnes", 1e6], ["ounces", 28.349523125], ["pounds", 453.59237], ["stones", 6350.29318]]],
    ["Temperature", [["°C", 1, 0], ["°F", 5 / 9, -32], ["kelvins", 1, -273.15]]],
    ["Cooking", [["millilitres", 1], ["litres", 1000], ["teaspoons", 4.92892159375], ["tablespoons", 14.78676478125], ["fluid ounces (US)", 29.5735295625], ["cups (US)", 236.5882365], ["pints (US)", 473.176473], ["gallons (US)", 3785.411784]]],
    ["Speed", [["km/h", 1 / 3.6], ["mph", 0.44704], ["metres a second", 1], ["knots", 1852 / 3600]]],
    ["Area", [["square metres", 1], ["square feet", 0.09290304], ["hectares", 1e4], ["acres", 4046.8564224], ["square kilometres", 1e6], ["square miles", 2589988.110336]]],
    ["Time", [["seconds", 1], ["minutes", 60], ["hours", 3600], ["days", 86400], ["weeks", 604800], ["years", 31556952]]],
    ["Data", [["megabytes", 1], ["gigabytes", 1000], ["terabytes", 1e6], ["mebibytes", 1.048576], ["gibibytes", 1073.741824]]]
]
function convert(v, from, to) { return ((v + (from[2] || 0)) * from[1]) / to[1] - (to[2] || 0) }

// Days since the last new moon, how much of it is lit (0 to 1), its name, and the next full moon.
function moon(ms) {
    const month = 29.530588853, age = (((ms - Date.UTC(2000, 0, 6, 18, 14)) / 86400000) % month + month) % month
    const names = ["New moon", "Waxing crescent", "First quarter", "Waxing gibbous", "Full moon", "Waning gibbous", "Last quarter", "Waning crescent"]
    return {age: age, lit: (1 - Math.cos(2 * Math.PI * age / month)) / 2, name: names[Math.floor(age / month * 8 + 0.5) % 8],
            full: ms + ((month / 2 - age + month) % month) * 86400000, fresh: ms + (month - age) * 86400000}
}
// Sunrise and sunset in ms for the day that holds `ms`, after NOAA's general formulas. null: the sun stays up or down all day.
function sun(latitude, longitude, y, m, d) {
    const rad = Math.PI / 180, day = Math.round((Date.UTC(y, m, d) - Date.UTC(y, 0, 1)) / 86400000) + 1
    const g = 2 * Math.PI / 365 * (day - 1)
    const eq = 229.18 * (0.000075 + 0.001868 * Math.cos(g) - 0.032077 * Math.sin(g) - 0.014615 * Math.cos(2 * g) - 0.040849 * Math.sin(2 * g))
    const decl = 0.006918 - 0.399912 * Math.cos(g) + 0.070257 * Math.sin(g) - 0.006758 * Math.cos(2 * g) + 0.000907 * Math.sin(2 * g) - 0.002697 * Math.cos(3 * g) + 0.00148 * Math.sin(3 * g)
    const c = Math.cos(90.833 * rad) / (Math.cos(latitude * rad) * Math.cos(decl)) - Math.tan(latitude * rad) * Math.tan(decl)
    if (c > 1 || c < -1) return {up: c < -1}
    const ha = Math.acos(c) / rad, base = Date.UTC(y, m, d)
    return {rise: base + (720 - 4 * (longitude + ha) - eq) * 60000, set: base + (720 - 4 * (longitude - ha) - eq) * 60000}
}

function plain(html) {
    const named = {amp: "&", lt: "<", gt: ">", quot: "\"", apos: "'", nbsp: " ", hellip: "…", mdash: "—", ndash: "–", rsquo: "’", lsquo: "‘", ldquo: "“", rdquo: "”", eacute: "é"}
    const decode = s => s.replace(/&(#x[0-9a-f]+|#\d+|\w+);/gi, (all, n) => {
        if (n[0] !== "#") return named[n] === undefined ? all : named[n]
        const code = n[1] === "x" || n[1] === "X" ? parseInt(n.slice(2), 16) : Number(n.slice(1))
        return code > 0 && code < 0x110000 ? String.fromCodePoint(code) : ""
    })
    // Feeds often hold escaped HTML, so both are undone twice.
    let s = String(html || "").replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1")
    for (let i = 0; i < 2; i++) s = decode(s.replace(/<(style|script)[\s\S]*?<\/\1>/gi, "").replace(/<[a-z\/!][^>]*>/gi, " "))
    return s.replace(/\s+/g, " ").trim()
}
// RSS and Atom: [{title, text, link, at}]
function feed(xml) {
    const out = [], items = String(xml).match(/<(item|entry)[\s>][\s\S]*?<\/\1>/g) || []
    for (const x of items.slice(0, 60)) {
        const tag = n => { const m = x.match(new RegExp("<" + n + "(?:\\s[^>]*)?>([\\s\\S]*?)</" + n + ">")); return m ? m[1] : "" }
        const title = plain(tag("title")), link = plain(tag("link")) || ((x.match(/<link[^>]*href="([^"]*)"/) || [])[1] || "").replace(/&amp;/g, "&")
        if (title) out.push({title: title, text: plain(tag("description") || tag("summary") || tag("content")).slice(0, 900), link: /^https?:\/\//.test(link) ? link : "", at: Date.parse(tag("pubDate") || tag("updated") || tag("published")) || 0})
    }
    return out
}
// Wiktionary's answer: [{part, lines}] for English.
function meanings(answer) {
    return ((answer || {}).en || []).map(p => ({part: p.partOfSpeech, lines: (p.definitions || []).map(d => plain(d.definition)).filter(Boolean).slice(0, 4)})).filter(p => p.lines.length).slice(0, 6)
}
function wifi(name, password) {
    const e = s => s.replace(/([\\;,:"])/g, "\\$1")
    return password ? "WIFI:T:WPA;S:" + e(name) + ";P:" + e(password) + ";;" : "WIFI:T:nopass;S:" + e(name) + ";;"
}
function span(ms) {
    const s = Math.max(0, Math.ceil(ms / 1000)), h = Math.floor(s / 3600), two = n => String(n).padStart(2, "0")
    return h ? h + ":" + two(Math.floor(s / 60) % 60) + ":" + two(s % 60) : Math.floor(s / 60) + ":" + two(s % 60)
}
