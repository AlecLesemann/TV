// node apps/tools/tests/logic.mjs
import fs from "node:fs"; import assert from "node:assert";
const src = fs.readFileSync(new URL("../qml/logic.js", import.meta.url), "utf8").replace(".pragma library", "");
const L = new Function(src + "; return {calculate, show, units, convert, moon, sun, feed, plain, meanings, wifi, span}")();
const c = (s, v) => assert.equal(L.show(L.calculate(s)), v, s);
c("0.1+0.2", "0.3"); c("2+3×4", "14"); c("(2+3)×4", "20"); c("200+10%", "220"); c("200−10%", "180"); c("50%×80", "40"); c("-5+3", "-2"); c("2(3+4)", "14"); c("1/0", ""); c("2+", ""); c("1234567×1", "1,234,567"); c("10÷4", "2.5"); c("1..2", ""); c("", "");
const u = (cat, a, b) => { const l = L.units.find((x) => x[0] === cat)[1]; return [l.find((x) => x[0] === a), l.find((x) => x[0] === b)]; };
const near = (a, b, e, w) => assert(Math.abs(a - b) < e, `${w}: ${a} is not ${b}`);
near(L.convert(100, ...u("Temperature", "°C", "°F")), 212, 1e-9, "boiling"); near(L.convert(0, ...u("Temperature", "kelvins", "°C")), -273.15, 1e-9, "zero"); near(L.convert(1, ...u("Length", "miles", "kilometres")), 1.609344, 1e-9, "mile"); near(L.convert(2, ...u("Cooking", "cups (US)", "tablespoons")), 32, 1e-6, "cups");
// Full moon 2026-12-24 01:28 UTC and new moon 2027-01-07 20:24 UTC; the mean moon can be off by up to 15 hours.
near(L.moon(Date.UTC(2026, 11, 20)).full, Date.UTC(2026, 11, 24, 1, 28), 16 * 36e5, "full moon"); near(L.moon(Date.UTC(2027, 0, 2)).fresh, Date.UTC(2027, 0, 7, 20, 24), 16 * 36e5, "new moon");
assert(L.moon(Date.UTC(2026, 11, 24)).lit > 0.97);
// Vancouver, 21 June 2026: about 05:06 and 21:21 PDT.
const s = L.sun(49.28, -123.12, 2026, 5, 21); near(s.rise, Date.UTC(2026, 5, 21, 12, 6), 4 * 6e4, "sunrise"); near(s.set, Date.UTC(2026, 5, 22, 4, 21), 4 * 6e4, "sunset"); assert.deepEqual(L.sun(80, 0, 2026, 5, 21), { up: true });
const f = L.feed(`<rss><channel><title>No</title><item><title><![CDATA[Cats &amp; dogs]]></title><description>&lt;p&gt;It&amp;#39;s &lt;b&gt;fine&lt;/b&gt;&lt;/p&gt;</description><link>https://x.example/1</link><pubDate>Sat, 02 Jan 2027 10:00:00 GMT</pubDate></item></channel></rss>`);
assert.deepEqual(f, [{ title: "Cats & dogs", text: "It's fine", link: "https://x.example/1", at: Date.UTC(2027, 0, 2, 10) }]);
assert.equal(L.feed(`<feed><entry><title type="html">A &lt; B</title><link rel="alternate" href="https://x.example/?a=1&amp;b=2"/><updated>2027-01-02T10:00:00Z</updated></entry></feed>`)[0].link, "https://x.example/?a=1&b=2");
assert.deepEqual(L.meanings({ en: [{ partOfSpeech: "Noun", definitions: [{ definition: "<span>A <a href='x'>cat</a></span>" }, { definition: "" }] }] }), [{ part: "Noun", lines: ["A cat"] }]);
assert.equal(L.wifi("My;net", 'a"b'), 'WIFI:T:WPA;S:My\\;net;P:a\\"b;;'); assert.equal(L.span(61000), "1:01"); assert.equal(L.span(3661000), "1:01:01");
console.log("logic ok");
