// Tests the player screen in real Chromium with the real PlayerLink and the remote navigation extension.
// YouTube and Google are stand-ins on this machine, so nothing here says how the real ones behave.
// usage: [PART=1|2] [ONLY=regular expression for test names] run.mjs PLAYERLINK_TEST [SCREENSHOT_DIR]     The port is fixed: to run both parts at once, give each its
// own network (unshare -n, then ip link set lo up).
//     needs playwright, ffmpeg, openssl
import { createRequire } from "node:module";
import { execFileSync, spawn } from "node:child_process";
import fs from "node:fs"; import https from "node:https"; import os from "node:os"; import path from "node:path";
const { chromium } = createRequire(import.meta.url)("playwright");
const here = import.meta.dirname, tmp = fs.mkdtempSync(path.join(os.tmpdir(), "player-")), shots = process.argv[3];
const webnav = path.resolve(here, "../../../../services/appd/webnav");
execFileSync("ffmpeg", ["-loglevel", "error", "-f", "lavfi", "-i", "testsrc=s=320x180:r=5:d=120", "-c:v", "libvpx", "-g", "5", `${tmp}/video.webm`]);
execFileSync("openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", `${tmp}/k`, "-out", `${tmp}/c`, "-days", "2", "-subj", "/CN=www.youtube.com"], { stdio: "ignore" });
let offline = false;
const seen = [];
const site = https.createServer({ key: fs.readFileSync(`${tmp}/k`), cert: fs.readFileSync(`${tmp}/c`) }, (q, r) => {
  const host = q.headers.host, p = q.url.split("?")[0];
  seen.push({ url: host + q.url, referer: q.headers.referer });
  if (offline) return q.socket.destroy();
  const send = (type, body, more = {}) => { r.writeHead(200, { "Content-Type": type, ...more }); r.end(body); };
  if (host.startsWith("accounts.")) return send("text/html", `<input id=mail type=email><button id=go onclick="location='https://www.youtube.com/signin?next=/'">Next</button>`);
  if (p === "/signin") { r.writeHead(302, { Location: "/", "Set-Cookie": "premium=1; Secure; SameSite=None; Path=/; Max-Age=999999" }); return r.end(); }
  if (p === "/forbidden") { r.writeHead(403); return r.end(); }
  if (p === "/iframe_api") return send("text/javascript", fs.readFileSync(`${here}/iframe_api.js`));
  if (p.startsWith("/embed/")) return send("text/html", fs.readFileSync(`${here}/embed.html`));
  if (p === "/video.webm") {
    const all = fs.readFileSync(`${tmp}/video.webm`), m = /bytes=(\d+)-(\d*)/.exec(q.headers.range || ""), a = m ? +m[1] : 0, b = m && m[2] ? +m[2] : all.length - 1;
    r.writeHead(m ? 206 : 200, { "Content-Type": "video/webm", "Accept-Ranges": "bytes", "Content-Length": b - a + 1, ...(m && { "Content-Range": `bytes ${a}-${b}/${all.length}` }) });
    return r.end(all.subarray(a, b + 1));
  }
  if (p.startsWith("/picture/")) return send("image/svg+xml", `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 9"><rect width="16" height="9" fill="hsl(${p.split("/")[2] * 31} 45% 40%)"/></svg>`);
  send("text/html", `<a href="/x">front page</a><img src="http://player.localhost:47800/commands">`);
}).listen(0, "127.0.0.1");
await new Promise((d) => site.once("listening", d));

let events = [], link;
function startLink() {
  link = spawn(process.argv[2], { stdio: ["pipe", "pipe", "inherit"] });
  let rest = "";
  link.stdout.on("data", (d) => { const l = (rest + d).split("\n"); rest = l.pop(); events.push(...l.map((x) => JSON.parse(x))); });
}
const send = (c) => link.stdin.write(JSON.stringify(c) + "\n");
const sleep = (ms) => new Promise((d) => setTimeout(d, ms));
async function until(what, f, ms = 8000) {
  const end = Date.now() + ms;
  for (;;) { let v; try { v = await f(); } catch {} if (v) return v; if (Date.now() > end) throw new Error("timed out: " + what + " " + JSON.stringify(events.slice(-4))); await sleep(50); }
}
const event = (type, more = () => true) => until("event " + type, () => events.find((e) => e.type === type && more(e)));
const open = () => chromium.launchPersistentContext(`${tmp}/profile`, {
  channel: "chromium", headless: true, ignoreHTTPSErrors: true, viewport: { width: 1280, height: 720 },
  args: [`--disable-extensions-except=${webnav}`, `--load-extension=${webnav}`, "--autoplay-policy=no-user-gesture-required", "--no-proxy-server",
    `--host-resolver-rules=MAP *.youtube.com:443 127.0.0.1:${site.address().port}, MAP accounts.google.com:443 127.0.0.1:${site.address().port}`],
});
const has = (c) => page.evaluate((c) => document.body.classList.contains(c), c);
const frame = () => page.frames().find((f) => f.url().includes("/embed/"));
const v = (x) => frame().evaluate((x) => { const v = document.querySelector("video"); return x === "t" ? v.currentTime : x === "paused" ? v.paused : window[x]; }, x);
async function key(k) {
  if (!k.startsWith("Media")) return page.keyboard.press(k);
  const cdp = await ctx.newCDPSession(page); // Playwright does not know all of these
  for (const type of ["rawKeyDown", "keyUp"]) await cdp.send("Input.dispatchKeyEvent", { type, key: k });
  await cdp.detach();
}
const active = () => page.evaluate(() => document.activeElement.textContent);
const video = (id, more) => ({ type: "play", video: { id, title: "A video called " + id, by: "Channel", start: 0, live: false, hasNext: false, channel: "Channel", captions: false, look: process.env.LOOK ?? "tube", likes: true, ...more } });
const plays = (id) => until(id + " plays", async () => frame().url().includes("/" + id + "?") && !(await v("paused")));
const shot = async (n) => shots && page.screenshot({ path: `${shots}/${n}.png` });
let failed = 0, ctx, page;
let part = 1; const wanted = +process.env.PART || 0;
async function test(name, f) { if ((wanted && part !== wanted) || (process.env.ONLY && !new RegExp(process.env.ONLY).test(name))) return; try { await f(); console.log("ok  ", name); } catch (e) { failed++; console.log("FAIL", name, "\n    ", e.message.split("\n")[0]); await shot("fail-" + failed).catch(() => {}); } }
const ok = (c, m) => { if (!c) throw new Error(m); };

startLink();
send(video("first", { start: 30, hasNext: true })); // before the browser is there, as in the app
ctx = await open(); page = ctx.pages()[0];
await page.goto("http://player.localhost:47800/");
await test("starts with the command given earlier, at its position, naming us to YouTube", async () => {
  await plays("first"); await event("progress", (e) => e.position >= 30);
  const e = seen.find((s) => s.url.includes("/embed/first")); ok(e.referer === "http://player.localhost:47800/", "referer " + e.referer);
});
await test("codecs are hidden only where H.264 hardware gains by it, and then at once", async () => {
  await sleep(1000); ok(!(await v("h264Only")), "hidden without hardware");
  await ctx.serviceWorkers()[0].evaluate(async () => chooseCodecs({ h264: true, vp9: false, height: 1080, own: true }, (await chrome.tabs.query({}))[0].id)); await until("codecs", () => v("h264Only"));
});
const whole = () => page.evaluate(() => { const r = document.querySelector("iframe").getBoundingClientRect(); return r.width === innerWidth && r.height === innerHeight; });
const focused = (t) => until("focus on " + t, async () => (await active()).includes(t) || (await page.evaluate(() => document.activeElement.ariaLabel || "")) === t);
const more = (id) => ({ type: "more", id, description: "All about it.\n" + "More words. ".repeat(400), rows: ["Up next", "More from Channel"].map((title, r) => ({ title, items: Array.from({ length: 12 }, (_, i) => ({ title: `Row ${r} video ${i}`, image: `https://www.youtube.com/picture/${r * 12 + i}`, length: "12:3" + i % 10 })) })) });
await test("OK pauses and plays with the video full screen, showing YouTube's own bar", async () => {
  await plays("first"); await sleep(300); const n = await v("woke"); await key("Enter"); await until("pause", () => v("paused")); await until("bar", async () => (await v("woke")) > n); ok(!(await has("panel")), "panel"); ok(await whole(), "not full size"); await shot("paused");
  await key("Enter"); await until("play", async () => !(await v("paused")));
});
await test("Down scrolls to the panel: the video keeps its size, is not covered, and more than half stays in view", async () => {
  events = []; await key("ArrowDown"); await event("more"); send(more("first")); await sleep(500); ok(await whole(), "shrunk");
  const [a, b, h] = await page.evaluate(() => [document.querySelector("iframe").getBoundingClientRect().bottom, document.querySelector("#panel").getBoundingClientRect().top, innerHeight]); ok(a <= b + 0.5, "covers the video"); ok(a > h / 2, "too little in view"); await focused("Pause"); await shot("panel");
});
await test("Left and Right move between buttons", async () => { await key("ArrowRight"); await focused("Next"); await key("ArrowLeft"); await key("ArrowLeft"); await focused("Previous"); });
await test("Description opens, scrolls, and Back closes only it", async () => { await key("ArrowLeft"); await focused("Description"); await key("Enter"); await key("ArrowDown"); ok(await page.evaluate(() => document.querySelector("#about").scrollTop > 0), "no scrolling"); await shot("description"); await key("Escape"); ok((await has("panel")) && !(await has("about")), "wrong state"); });
const press = (name) => page.evaluate((n) => document.querySelector(`[aria-label=${n}]`).click(), name);
const card = () => page.evaluate(() => { const r = document.activeElement.getBoundingClientRect(), l = document.activeElement.parentNode.getBoundingClientRect(); return r.top >= l.top - 1 && (r.bottom <= l.bottom + 1 || r.height > l.height); });
const said = (parent, page, n, next) => ({ type: "comments", id: "first", parent, page, next, problem: "", items: Array.from({ length: n }, (_, i) => ({ id: `${parent || "t"}${page}${i}`, author: "@viewer" + i, ago: "2 days ago", image: `https://www.youtube.com/picture/${i}`, text: i === 1 ? "A long one. ".repeat(150) : `Comment ${page}${i} <b>as written</b>`, likes: i % 2 ? "1.2K" : "", replies: parent ? 0 : i * 2 })) });
await test("Like tells the app; a refusal takes it back and says why", async () => {
  await press("Like"); ok(!(await has("message")), "asks to sign in"); await event("like", (e) => e.on && e.id === "first"); ok(await page.evaluate(() => document.querySelector("[aria-label=Like]").ariaPressed === "true"), "not shown");
  send({ type: "liked", id: "first", on: false, problem: "Not today." }); await until("notice", async () => (await page.textContent("#by")) === "Not today."); ok(await page.evaluate(() => document.querySelector("[aria-label=Like]").ariaPressed === "false"), "still shown");
});
await test("without the permission, Like offers a new sign-in, and Back goes on with the video", async () => {
  await page.evaluate(() => { video.likes = false; }); await press("Like"); ok(await has("message"), "no offer"); await shot("sign-in-again"); await key("Escape"); ok(!(await has("message")) && (await has("panel")), "left"); await until("play", async () => !(await v("paused"))); await focused("Like"); await page.evaluate(() => { video.likes = true; });
});
await test("comments: below the whole video, with more as you go down; OK opens the replies, Back returns to the same one", async () => {
  events = []; await key("ArrowRight"); await focused("Comments"); await key("Enter"); await event("comments", (e) => e.parent === "" && e.page === ""); send(said("", "", 12, "p2")); await focused("Comment 0 <b>as written</b>"); await sleep(900); ok(await whole(), "shrunk"); await shot("comments");
  for (let i = 0; i < 8; i++) { await key("ArrowDown"); await sleep(60); ok(await card(), "off screen at " + i); } await event("comments", (e) => e.page === "p2"); send(said("", "p2", 3, "")); await until("more", () => page.evaluate(() => document.querySelectorAll("#threads button").length === 15));
  for (let i = 0; i < 7; i++) await key("ArrowUp"); await focused("A long one."); events = []; await key("Enter"); await event("comments", (e) => e.parent === "t1"); send(said("t1", "", 2, "")); await until("replies", () => page.evaluate(() => document.querySelectorAll("#replies button").length === 3)); await shot("replies");
  for (let i = 0; i < 12; i++) await key("ArrowDown"); await focused("A long one."); ok(await page.evaluate(() => document.activeElement === document.querySelector("#replies").lastChild.previousSibling), "not at the end");
  await key("Escape"); await focused("A long one."); ok(await has("comments"), "closed"); await key("Escape"); ok((await has("panel")) && !(await has("comments")), "wrong state"); await focused("Comments");
});
await test("comments that are turned off say so; Back still works", async () => {
  await page.evaluate(() => { threads.video = ""; }); await press("Comments"); send({ type: "comments", id: "first", parent: "", page: "", items: [], next: "", problem: "Comments are turned off for this video." }); await until("reason", async () => (await page.textContent("#threads")).includes("turned off")); await key("ArrowDown"); await key("Escape"); await focused("Comments"); await key("ArrowRight");
});
await test("Down goes through the rows, which remember their place; OK opens a video", async () => {
  await key("ArrowDown"); await focused("Row 0 video 0"); for (let i = 0; i < 6; i++) await key("ArrowRight"); await focused("Row 0 video 6"); await sleep(500); await shot("row");
  ok(await page.evaluate(() => { const r = document.activeElement.getBoundingClientRect(); return r.left >= 0 && r.right <= innerWidth && r.bottom <= innerHeight; }), "focus is off screen");
  await key("ArrowDown"); await focused("Row 1 video 0"); await sleep(300); ok(await page.evaluate(() => { const r = document.activeElement.getBoundingClientRect(); return r.bottom <= innerHeight; }), "second row is off screen");
  await key("ArrowUp"); await focused("Row 0 video 6"); events = []; await key("Enter"); await event("open", (e) => e.row === 0 && e.index === 6 && e.id === "first");
});
await test("captions keep the panel and the place in the video", async () => { const t = await v("t"); await page.evaluate(() => document.querySelector("[aria-label=Captions]").click()); await event("captions", (e) => e.on); await sleep(300); await plays("first"); ok(await has("panel"), "panel closed"); ok((await v("t")) >= t - 2, "lost the place"); await page.evaluate(() => document.querySelector("[aria-label=Captions]").click()); await sleep(300); await plays("first"); });
await test("Up from the buttons, and Back, return to the whole video", async () => { await key("Escape"); ok(!(await has("panel")), "stays"); await key("ArrowDown"); await key("ArrowUp"); ok(!(await has("panel")), "stays after Up"); });
await test("Right without the panel jumps, several presses at once", async () => { await plays("first"); await sleep(500); const t = await v("t"); await key("ArrowRight"); await key("ArrowRight"); await key("ArrowRight"); await until("jump", async () => (await v("t")) > t + 28); ok((await v("t")) < t + 36, "too far"); ok(!(await has("panel")), "panel"); });
await test("media keys", async () => { await sleep(800); const t = await v("t"); await key("MediaRewind"); await until("rewind", async () => (await v("t")) < t - 20); await key("MediaPlayPause"); await until("pause", () => v("paused")); await key("MediaPlayPause"); await until("play", async () => !(await v("paused"))); });
await test("air mouse: scrolling opens and closes the panel; moving does not; a click pauses and the remote still works", async () => {
  await page.mouse.move(300, 100); await page.mouse.move(320, 120, { steps: 3 }); await sleep(600); ok(!(await has("panel")), "opened by moving");
  await page.mouse.wheel(0, 100); await until("panel", () => has("panel")); await sleep(400); await page.mouse.wheel(0, -100); await until("closed", async () => !(await has("panel"))); await sleep(400);
  await page.mouse.click(320, 120); await until("pause", () => v("paused")); await sleep(300); await key("MediaPlayPause"); await until("play", async () => !(await v("paused"))); ok(await page.evaluate(() => document.activeElement.localName !== "iframe"), "video kept the keys");
});
await test("the panel leaves by itself while playing", async () => { await key("ArrowDown"); ok(await has("panel"), "no panel"); await until("hidden", async () => !(await has("panel")), 13000); });
await test("Menu lends a pointer to YouTube's own buttons; Back returns the keys", async () => {
  await key("ContextMenu"); await sleep(600); await key("Enter"); await until("click", async () => (await v("skipped")) === 1); await shot("pointer");
  await key("Escape"); await sleep(500); await key("MediaPlayPause"); await until("pause", () => v("paused")); await sleep(200); await key("Enter"); await until("play", async () => !(await v("paused")));
  ok(!events.some((e) => e.type === "left"), "left the video");
});
const menuAt = (t) => until("menu at " + t, () => frame().evaluate((t) => document.activeElement.textContent === t && !!document.activeElement.style.outline, t));
await test("the panel tells the quality, and its button opens YouTube's own list, for the remote's keys", async () => {
  await plays("first"); await event("quality"); await key("ArrowDown"); ok((await page.textContent("[aria-label=Quality]")).includes("Quality 480p"), "label");
  await page.evaluate(() => { video.channel = "A channel with quite a long name"; speed = 1.25; draw(); }); await sleep(400); await shot("buttons");
  ok(await page.evaluate(() => { const b = [...document.querySelectorAll("#buttons button:not([hidden])")].map((e) => [e.offsetLeft, e.offsetLeft + e.offsetWidth]), p = document.querySelector("#buttons"); return b.every((r, i) => !i || r[0] >= b[i - 1][1]) && p.scrollWidth <= p.clientWidth; }), "buttons overlap or do not fit");
  for (let i = 0; i < 4; i++) await key("ArrowRight"); await focused("Quality"); await press("Quality");
  await menuAt("480p"); await shot("quality"); ok((await frame().evaluate(() => chosenQuality())) === "480p", "chose by itself");
  await key("ArrowUp"); await key("ArrowUp"); await menuAt("1080p"); await key("Enter"); await event("quality", (e) => e.quality === "hd1080"); await sleep(800);
  await key("ArrowDown"); ok(await has("panel"), "keys not back"); ok((await page.textContent("[aria-label=Quality]")).includes("1080p"), "new label"); await event("menu", (e) => e.step === "open");
});
await test("Back closes the quality list without a choice; on Auto it opens as well", async () => {
  send(video("auto")); await plays("auto"); await sleep(300); await press("Quality"); await menuAt("1080p"); await key("Escape"); await sleep(500);
  ok(await frame().evaluate(() => !document.querySelector("bottom-sheet-container:not([hidden])") && chosenQuality() === "Auto"), "menu stays or chose"); await key("MediaPlayPause"); await until("pause", () => v("paused")); await key("MediaPlayPause"); ok(!events.some((e) => e.type === "left"), "left the video");
});
await test("skipping shows the controls of the new layout for a while, a pause as long as it lasts", async () => { send(video("third")); await plays("third"); await sleep(300); await key("ArrowRight"); await key("ArrowRight"); await until("controls", async () => (await v("shows")) === 1); await sleep(300); ok((await v("shows")) === 1, "hidden at once"); await key("Enter"); await until("pause", () => v("paused")); await sleep(4500); ok((await v("shows")) === 1, "hidden while paused"); await key("Enter"); await until("hidden after a while", async () => (await v("shows")) === 2); await sleep(500); ok((await v("shows")) === 2, "shown again"); });
await test("the older layout: list, choice, and Back step by step", async () => {
  send(video("old")); await plays("old"); await sleep(300); await press("Quality"); await menuAt("480p"); await key("ArrowUp"); await menuAt("720p"); await key("Enter"); await event("quality", (e) => e.quality === "hd720"); await sleep(800);
  await press("Quality"); await menuAt("720p"); await key("Escape"); await sleep(500); ok(await frame().evaluate(() => document.activeElement.textContent.startsWith("Quality 720p") || document.activeElement.textContent.startsWith("Speed")), "not in the main menu"); await key("Escape"); await sleep(600);
  ok(await frame().evaluate(() => document.querySelector(".ytp-settings-menu").style.display === "none"), "menu stays");
});
await test("without that menu the pointer is lent instead", async () => { send(video("changed", { hasNext: true })); await plays("changed"); await sleep(300); await press("Quality"); await event("menu", (e) => e.step === "no gear"); await sleep(600); await key("Enter"); await until("click", async () => (await v("skipped")) === 1); await key("Escape"); await sleep(400); });
part = 2; // does not need the tests before it
await test("Next asks the app; the next video does not inherit the position", async () => {
  await key("MediaTrackNext"); await event("next"); events = []; send(video("second")); await plays("second"); await event("progress", (e) => e.id === "second"); await sleep(300);
  const p = events.filter((e) => e.type === "progress"); ok(p.every((e) => e.id !== "second" || e.position < 8), JSON.stringify(p));
});
await test("a page that dies goes on with its video", async () => { send(video("second", { start: 50 })); await until("50 s", async () => (await v("t")) > 50); await page.reload(); await plays("second"); await until("position", async () => (await v("t")) > 49); });
await test("a video that stops loading is loaded again by itself", async () => { await page.evaluate("stall = 4000"); events = []; send(video("stuckonce")); await event("stalled", (e) => !e.retried); await plays("stuckonce"); ok(!(await has("message")), "message"); });
await test("if that does not help, the viewer is told, and can go on", async () => {
  await page.evaluate("stall = 2500"); events = []; send(video("stuck", { start: 40 })); await event("stalled", (e) => e.retried); await until("message", async () => (await page.textContent("#message h1")).includes("stopped loading")); await shot("stalled");
  await page.evaluate("stall = 20000"); await key("ArrowRight"); await key("Enter"); await until("loads again", () => frame()); await until("quality list", () => frame().evaluate(() => /^(480p|Auto)$/.test(document.activeElement.textContent))); await key("Escape"); await sleep(300); await key("Escape"); await sleep(500);
});
await test("loaded but not moving: says that the sound is stuck, and plays without it", async () => {
  await page.evaluate("stall = 3500"); events = []; send(video("silent")); await until("message", async () => (await page.textContent("#message h1")).includes("loaded but doesn't start"), 16000); await shot("silent"); await key("Enter"); await plays("silent"); await page.evaluate("stall = 20000"); await sleep(300); await key("Escape"); await event("left");
});
await test("error 5: loads again once at the same place", async () => { events = []; send(video("breaksonce", { start: 40 })); await event("stalled", (e) => e.code === 5 && e.position > 41); await plays("breaksonce"); ok((await v("t")) > 41, "lost the place"); ok(!(await v("h264Only")), "codecs still hidden"); const e = events.filter((e) => e.type === "stalled"); ok(e.length === 1, "told twice"); ok(e[0].requests.some((r) => r.endsWith("403 youtube.com/forbidden")), JSON.stringify(e[0])); ok(e[0].stats.ready === 4, "no stats"); ok(!(await has("message")), "message"); });
await test("error 5 again: says so, and Back leaves", async () => { events = []; send(video("broken")); await event("stalled", (e) => e.retried); await until("message", async () => (await page.textContent("#message h1")).includes("YouTube stopped this video")); await shot("error5"); await key("Escape"); await event("left"); });
await test("a pause is not a stall", async () => { send(video("second")); await plays("second"); await page.evaluate("stall = 3000"); events = []; await key("Enter"); await until("pause", () => v("paused")); await sleep(4500); ok(!events.some((e) => e.type === "stalled"), "took the pause for a stall"); await key("Enter"); await until("play", async () => !(await v("paused"))); await sleep(3500); ok(!events.some((e) => e.type === "stalled"), "took playing for a stall"); await page.evaluate("stall = 20000"); });
await test("the end is reported", async () => { events = []; send(video("short", { start: 118 })); await event("ended"); ok(events.some((e) => e.type === "progress" && e.ended), "no progress"); });
await test("Back leaves, and nothing keeps running", async () => { send(video("third")); await plays("third"); await sleep(300); events = []; await key("Escape"); await event("left"); ok(!(await page.$("iframe")), "frame remains"); });
await test("owner forbids embedding: offers the website", async () => { send(video("owner")); await until("message", () => has("message")); await shot("owner"); events = []; await key("Enter"); await event("website", (e) => e.id === "owner"); });
await test("removed video", async () => { send(video("gone")); await until("message", async () => (await page.textContent("#message h1")).includes("isn't available")); events = []; await key("Enter"); await event("left"); });
await test("one-time sign-in returns to the player by itself", async () => {
  send({ type: "signin", url: "https://accounts.google.com/ServiceLogin?service=youtube" }); await page.waitForSelector("#go"); await sleep(500); await page.click("#go");
  await until("message", async () => (await page.textContent("#message h1")).includes("signed in")); await shot("signed-in"); events = []; await key("Enter"); await event("left"); send(video("fourth")); await plays("fourth"); ok(await v("signedIn"), "no cookie in the video"); ok(!(await v("h264Only")), "signing in hid codecs");
});
await test("error 5 again: signing in to the player goes on with the video", async () => {
  send(video("broken", { start: 40, hasNext: true })); await until("message", async () => (await page.textContent("#message h1")).includes("YouTube stopped this video")); await shot("error5-next"); events = []; await key("ArrowRight"); await key("Enter"); await event("signin");
  send({ type: "signin", url: "https://accounts.google.com/ServiceLogin?service=youtube" }); await page.waitForSelector("#go"); await sleep(500); await page.click("#go");
  await until("message", async () => (await page.textContent("#message h1")).includes("signed in")); await shot("signed-in-after"); await key("Enter"); await until("the video", async () => !(await has("message")) && (await page.evaluate("video && video.id")) === "broken"); ok((await page.evaluate("video.start")) >= 40, "lost the place");
});
await test("Back out of the sign-in returns to the app", async () => { send({ type: "signin", url: "https://accounts.google.com/ServiceLogin" }); await page.waitForSelector("#go"); await sleep(700); events = []; await page.evaluate(() => document.activeElement.blur()); await key("Escape"); await event("left"); });
await test("another site cannot take the connection", async () => {
  send(video("fifth")); await plays("fifth"); events = []; const other = await ctx.newPage(); await other.goto("https://www.youtube.com/"); await sleep(700); await other.close();
  ok(!events.some((e) => e.type === "connected"), "connection replaced");
});
await ctx.close(); ctx = await open(); page = ctx.pages()[0]; send(video("sixth")); await page.goto("http://player.localhost:47800/");
await test("the sign-in is still there after the browser restarts", async () => { await plays("sixth"); ok(await v("signedIn"), "signed out"); });
await test("offline: says so, and Try again works", async () => { await page.goto("about:blank"); offline = true; send(video("seventh")); await page.goto("http://player.localhost:47800/"); await until("message", async () => (await page.textContent("#message h1")).includes("can't be reached")); await shot("offline"); offline = false; await key("Enter"); await plays("seventh"); });
await test("closes when the app is gone", async () => { link.kill(); await until("closed", () => page.isClosed(), 15000); });
await ctx.close().catch(() => {}); link.kill(); site.close(); site.closeAllConnections(); fs.rmSync(tmp, { recursive: true, force: true });
console.log(failed ? failed + " failed" : "all passed"); process.exit(failed ? 1 : 0);
