"use strict";
const $ = (id) => document.getElementById(id);
const C = Crypto;
const same = (a, b) => a === C.hex(b);

// ---- Talking to the TV ----

let phone = null; // {id, key}: what pairing gave us
let session = null; // {s, mac, enc, c}
try { phone = JSON.parse(localStorage.getItem("phone")); } catch (e) {}

class Refused extends Error {}
async function post(path, body) {
  const gone = new AbortController(), timer = setTimeout(() => gone.abort(), 6000);
  try {
    const r = await fetch(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body), signal: gone.signal });
    const answer = await r.json().catch(() => ({}));
    if (!r.ok) throw new Refused(answer.error || "");
    return answer;
  } finally { clearTimeout(timer); }
}

async function pair(code, name) {
  const secret = C.mac(C.bytes(code), "tvos-pair"), n = C.nonce();
  const r = await post("/pair", { n, name, mac: C.hex(C.mac(secret, "pair", n, name)) });
  if (!same(r.mac, C.mac(secret, "paired", n, r.n, r.id))) throw new Refused("code");
  phone = { id: r.id, key: C.hex(C.mac(secret, "key", n, r.n, r.id)) };
  session = null;
  try { localStorage.setItem("phone", JSON.stringify(phone)); } catch (e) {} // a private tab stays connected until it closes
}

async function hello() {
  const key = C.unhex(phone.key), n = C.nonce(), r = await post("/hello", { id: phone.id, n });
  const derive = (what) => C.mac(key, what, n, r.n, r.s);
  if (!same(r.mac, derive("hello"))) throw new Refused("unknown");
  session = { s: r.s, mac: derive("mac"), enc: derive("enc"), replyMac: derive("reply-mac"), replyEnc: derive("reply-enc"), c: 0 };
}

async function command(what) {
  for (let again = false; ; again = true) {
    if (!session) await hello();
    const s = session, c = ++s.c, d = C.hex(C.stream(s.enc, c, C.bytes(JSON.stringify(what))));
    try {
      const r = await post("/do", { s: s.s, c, d, m: C.hex(C.mac(s.mac, s.s, c, d)) });
      if (!r.d) return {};
      if (!same(r.m, C.mac(s.replyMac, s.s, c, r.d))) throw new Refused("");
      return JSON.parse(new TextDecoder().decode(C.stream(s.replyEnc, c, C.unhex(r.d))));
    }
    catch (e) {
      // The TV restarted, or has not heard from us for long: introduce ourselves again, once.
      if (!(e instanceof Refused) || e.message !== "session" || again) throw e;
      session = null;
    }
  }
}

// One at a time, in order.
const queue = [];
let busy = false;
// The optional second part gets the TV's answer, or nothing when it didn't arrive.
async function send(what, then) {
  queue.push([what, then]);
  if (busy) return;
  busy = true;
  while (queue.length) {
    const [next, then] = queue.shift();
    try { const r = await command(next); note(r.error || ""); if (then) then(r.error ? null : r); }
    catch (e) { for (const [, t] of queue.splice(0)) if (t) t(null); explain(e); if (then) then(null); }
  }
  busy = false;
}

// ---- Screens ----

let noteTimer = 0;
function note(text) {
  clearTimeout(noteTimer);
  $("note").textContent = text;
  $("note").hidden = !text;
  if (text) noteTimer = setTimeout(() => note(""), 8000);
}
function explain(e) {
  const why = e instanceof Refused ? e.message : "away";
  if (why === "unknown") { show("pair"); note("The TV doesn't know this phone any more. Connect it again."); }
  else note({
    away: "Can't reach the TV. Check that it is on, and that this phone is on the same network. If the TV no longer lists this phone, scan its code again.",
    off: "Phone remotes are switched off in the TV's settings.",
    closed: "The code has expired. Choose Connect a phone on the TV again.",
    code: "That code isn't right. Check it on the TV.",
    full: "The TV has too many phones. Remove one in its settings.",
  }[why] || "That didn't work. Try again.");
}
function show(id) { for (const x of ["pair", "remote", "sheet"]) $(x).hidden = x !== id; }

const device = /iPhone|iPad/.exec(navigator.userAgent) || (/Android/.test(navigator.userAgent) ? ["Android phone"] : ["Phone"]);
$("name").value = device[0];

async function connect(code) {
  const clean = code.toUpperCase().replace(/[^0-9A-Z]/g, "").replace(/O/g, "0").replace(/[IL]/g, "1");
  if (clean.length !== 16) { note("The code has 16 letters and digits."); return; }
  try { await pair(clean, $("name").value.trim() || device[0]); show("remote"); note("Connected to the TV."); }
  catch (e) { explain(e); }
}
$("pairing").addEventListener("submit", (e) => { e.preventDefault(); connect($("code").value); });

// ---- Buttons ----

const buzz = () => { if (navigator.vibrate) navigator.vibrate(12); };
for (const b of document.querySelectorAll("[data-key]")) {
  let timer = 0, held = false, pressed = false;
  const key = () => send({ key: b.dataset.key });
  const repeat = () => { if (queue.length < 2) key(); timer = setTimeout(repeat, 130); };
  const end = () => { clearTimeout(timer); pressed = false; b.classList.remove("down"); };
  b.addEventListener("pointerdown", (e) => {
    if (e.button) return;
    pressed = true; held = false;
    b.classList.add("down");
    buzz();
    if (b.dataset.hold) timer = setTimeout(() => { held = true; buzz(); send({ key: b.dataset.hold }); }, 550);
    else { key(); if ("repeat" in b.dataset) timer = setTimeout(repeat, 420); }
  });
  b.addEventListener("pointerup", () => { if (pressed && b.dataset.hold && !held) key(); end(); });
  for (const x of ["pointercancel", "pointerleave"]) b.addEventListener(x, end);
  b.addEventListener("contextmenu", (e) => e.preventDefault());
  b.addEventListener("click", (e) => { if (e.detail === 0) key(); }); // from a keyboard or a screen reader
}
addEventListener("blur", () => document.querySelectorAll(".down").forEach((b) => b.dispatchEvent(new Event("pointercancel"))));

// ---- Keyboard ----

const field = $("text");
let sent = ""; // what the TV has of the field
$("typing").addEventListener("click", () => {
  const open = $("keyboard").hidden;
  $("keyboard").hidden = !open;
  $("typing").setAttribute("aria-expanded", open);
  field.value = sent = "";
  if (open) field.focus();
});
// Suggestions and autocorrect can change any part of the field: take back what differs, type what is new.
function typed() {
  const a = Array.from(sent), b = Array.from(field.value);
  let n = 0;
  while (n < a.length && n < b.length && a[n] === b[n]) n++;
  sent = field.value;
  if (a.length > n || b.length > n) send({ back: a.length - n, text: b.slice(n).join("") });
}
field.addEventListener("input", typed);
function done() { field.value = sent = ""; send({ submit: 1 }); }
field.addEventListener("keydown", (e) => {
  if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); done(); }
  else if (e.key === "Backspace" && field.value === "") send({ back: 1, text: "" });
});
$("done").addEventListener("click", done);
$("erase").addEventListener("click", () => { if (field.value) { field.value = Array.from(field.value).slice(0, -1).join(""); typed(); } else send({ back: 1, text: "" }); });
$("hide").addEventListener("click", () => { $("hide").textContent = field.classList.toggle("hidden") ? "Show text" : "Hide text"; });

// ---- Apps, links, photos and lists ----

const ask = (what) => new Promise((done) => send(what, done));
const make = (tag, text, parent) => { const e = document.createElement(tag); e.textContent = text; parent.append(e); return e; };
const titles = { apps: "Open an app", link: "Play from YouTube", photo: "Send a photo", lists: "Lists" };
const parts = { apps: openApps, lists: openLists };
for (const b of document.querySelectorAll("[data-sheet]")) b.addEventListener("click", () => {
  const name = b.dataset.sheet;
  for (const x in titles) $(x).hidden = x !== name;
  $("title").textContent = titles[name];
  show("sheet");
  if (parts[name]) parts[name]();
});
const leave = () => show("remote");
$("close").addEventListener("click", leave);

async function openApps() {
  const r = await ask({ ask: "apps" });
  if (!r) return;
  $("grid").replaceChildren();
  for (const a of r.apps) {
    const b = make("button", a.name, $("grid"));
    if (/^#[0-9a-f]{6}$/i.test(a.color || "")) b.style.borderColor = a.color;
    b.addEventListener("click", async () => { if (await ask({ open: a.id })) leave(); });
  }
}

$("link").addEventListener("submit", async (e) => {
  e.preventDefault();
  const youtube = $("address").value.trim();
  if (!/youtu\.?be/.test(youtube)) { note("That isn't a link to YouTube."); return; }
  if (await ask({ youtube })) { $("address").value = ""; leave(); note("Opening on the TV."); }
});

// Drawn again at the TV's size: quicker to send, and without the place where it was taken.
$("file").addEventListener("change", async () => {
  const file = $("file").files[0];
  $("file").value = "";
  if (!file) return;
  let bytes;
  try {
    const picture = await createImageBitmap(file), k = Math.min(1, 1920 / picture.width, 1920 / picture.height), c = document.createElement("canvas");
    c.width = Math.round(picture.width * k); c.height = Math.round(picture.height * k);
    c.getContext("2d").drawImage(picture, 0, 0, c.width, c.height);
    bytes = new Uint8Array(await (await new Promise((done) => c.toBlob(done, "image/jpeg", 0.85))).arrayBuffer());
  } catch (e) { note("This phone can't read that picture."); return; }
  const size = 18000;
  for (let at = 0; at < bytes.length; at += size) {
    const piece = { photo: btoa(String.fromCharCode(...bytes.subarray(at, at + size))) };
    if (at === 0) piece.first = 1;
    if (at + size >= bytes.length) piece.last = 1;
    if (!await ask(piece)) return;
    note("Sending, " + Math.min(99, Math.round(100 * (at + size) / bytes.length)) + "%");
  }
  leave(); note("The photo is on the TV.");
});

let lists = [], list = "";
async function openLists() { const r = await ask({ ask: "lists" }); if (r) { lists = r.lists; drawLists(); } }
function drawLists() {
  if (!lists.some((l) => l[0] === list)) list = lists.length ? lists[0][0] : "";
  $("names").replaceChildren(); $("lines").replaceChildren();
  for (const [name, lines] of lists) {
    const b = make("button", name, $("names"));
    b.setAttribute("aria-pressed", name === list);
    b.addEventListener("click", () => { list = name; drawLists(); });
    if (name === list) for (const [text, done] of lines) make("li", text, $("lines")).classList.toggle("ticked", done);
  }
}
$("adding").addEventListener("submit", async (e) => {
  e.preventDefault();
  const add = $("line").value.trim();
  if (!add || !list) return;
  const r = await ask({ list, add });
  if (r) { lists = r.lists; $("line").value = ""; drawLists(); }
  $("line").focus();
});

// ---- Start ----

// The code is taken out of the address at once, so that it doesn't stay in the phone's history.
const scanned = location.hash.slice(1);
if (scanned) history.replaceState(null, "", location.pathname);
if (scanned) { $("code").value = scanned; show("pair"); connect(scanned); }
else if (phone && phone.id && phone.key) { show("remote"); hello().catch(explain); }
else show("pair");
// Scanning a new code while the page is open changes only the part after #.
addEventListener("hashchange", () => location.reload());
