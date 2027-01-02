// Tests the player screen in real Chromium with the real PlayerLink and the remote navigation extension.
// YouTube and Google are stand-ins on this machine, so nothing here says how the real ones behave.
// usage: run.mjs PLAYERLINK_TEST [SCREENSHOT_DIR]     needs playwright, ffmpeg, openssl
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
  if (p === "/iframe_api") return send("text/javascript", fs.readFileSync(`${here}/iframe_api.js`));
  if (p.startsWith("/embed/")) return send("text/html", fs.readFileSync(`${here}/embed.html`));
  if (p === "/video.webm") {
    const all = fs.readFileSync(`${tmp}/video.webm`), m = /bytes=(\d+)-(\d*)/.exec(q.headers.range || ""), a = m ? +m[1] : 0, b = m && m[2] ? +m[2] : all.length - 1;
    r.writeHead(m ? 206 : 200, { "Content-Type": "video/webm", "Accept-Ranges": "bytes", "Content-Length": b - a + 1, ...(m && { "Content-Range": `bytes ${a}-${b}/${all.length}` }) });
    return r.end(all.subarray(a, b + 1));
  }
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
const video = (id, more) => ({ type: "play", video: { id, title: "A video called " + id, by: "Channel", start: 0, live: false, hasNext: false, captions: false, ...more } });
const plays = (id) => until(id + " plays", async () => frame().url().includes("/" + id + "?") && !(await v("paused")));
const shot = async (n) => shots && page.screenshot({ path: `${shots}/${n}.png` });
let failed = 0, ctx, page;
async function test(name, f) { try { await f(); console.log("ok  ", name); } catch (e) { failed++; console.log("FAIL", name, "\n    ", e.message.split("\n")[0]); await shot("fail-" + failed).catch(() => {}); } }
const ok = (c, m) => { if (!c) throw new Error(m); };

startLink();
send(video("first", { start: 30, hasNext: true })); // before the browser is there, as in the app
ctx = await open(); page = ctx.pages()[0];
await page.goto("http://player.localhost:47800/");
await test("starts with the command given earlier, at its position, naming us to YouTube", async () => {
  await plays("first"); await event("progress", (e) => e.position >= 30);
  const e = seen.find((s) => s.url.includes("/embed/first")); ok(e.referer === "http://player.localhost:47800/", "referer " + e.referer);
});
await test("H.264 choice reaches the video on the first start", () => until("codecs", () => v("h264Only")));
await test("OK pauses and shows the controls beside the video; OK again plays", async () => {
  await plays("first"); await sleep(300); await key("Enter"); await until("pause", () => v("paused")); await sleep(300); ok(await has("panel"), "no panel");
  const [a, b] = await page.evaluate(() => [document.querySelector("iframe").getBoundingClientRect().bottom, document.querySelector("#panel").getBoundingClientRect().top]); ok(a <= b, "covers the video"); await shot("controls");
  await key("Enter"); await until("play", async () => !(await v("paused")));
});
await test("Left and Right move between buttons; Back hides them", async () => { await key("ArrowRight"); ok((await active()).includes("10 s"), await active()); await key("Escape"); ok(!(await has("panel")), "panel stays"); });
await test("Right without controls jumps, several presses at once", async () => { const t = await v("t"); await key("ArrowRight"); await key("ArrowRight"); await key("ArrowRight"); await until("jump", async () => (await v("t")) > t + 28); ok((await v("t")) < t + 36, "too far"); });
await test("media keys", async () => { await sleep(800); const t = await v("t"); await key("MediaRewind"); await until("rewind", async () => (await v("t")) < t - 20); await key("MediaPlayPause"); await until("pause", () => v("paused")); await key("MediaPlayPause"); await until("play", async () => !(await v("paused"))); });
await test("controls hide by themselves while playing", async () => { await page.mouse.move(1, 1); await until("hidden", async () => !(await has("panel")), 8000); });
await test("air mouse over the video shows the controls; a click pauses and the remote still works", async () => {
  await page.mouse.move(300, 100); await sleep(600); await page.mouse.move(320, 120, { steps: 3 }); await until("panel", () => has("panel"));
  await page.mouse.click(320, 120); await until("pause", () => v("paused")); await sleep(300); await key("MediaPlayPause"); await until("play", async () => !(await v("paused"))); ok(await page.evaluate(() => document.activeElement.localName !== "iframe"), "video kept the keys");
});
await test("Menu lends a pointer to YouTube's own buttons; Back returns the keys", async () => {
  await key("ContextMenu"); await sleep(600); await key("Enter"); await until("click", async () => (await v("skipped")) === 1); await shot("pointer");
  await key("Escape"); await sleep(500); await key("MediaPlayPause"); await until("pause", () => v("paused")); await sleep(200); ok(await has("panel"), "keys not back"); await key("Enter"); await until("play", async () => !(await v("paused")));
  ok(!events.some((e) => e.type === "left"), "left the video");
});
await test("Next asks the app; the next video does not inherit the position", async () => {
  await key("MediaTrackNext"); await event("next"); events = []; send(video("second")); await plays("second"); await event("progress", (e) => e.id === "second"); await sleep(300);
  const p = events.filter((e) => e.type === "progress"); ok(p.every((e) => e.id === "first" || e.position < 8), JSON.stringify(p));
});
await test("a page that dies goes on with its video", async () => { send(video("second", { start: 50 })); await until("50 s", async () => (await v("t")) > 50); await page.reload(); await plays("second"); await until("position", async () => (await v("t")) > 49); });
await test("the end is reported", async () => { events = []; send(video("short", { start: 118 })); await event("ended"); ok(events.some((e) => e.type === "progress" && e.ended), "no progress"); });
await test("Back leaves, and nothing keeps running", async () => { send(video("third")); await plays("third"); await sleep(300); events = []; await key("Escape"); await event("left"); ok(!(await page.$("iframe")), "frame remains"); });
await test("owner forbids embedding: offers the website", async () => { send(video("owner")); await until("message", () => has("message")); await shot("owner"); events = []; await key("Enter"); await event("website", (e) => e.id === "owner"); });
await test("removed video", async () => { send(video("gone")); await until("message", async () => (await page.textContent("#message h1")).includes("isn't available")); events = []; await key("Enter"); await event("left"); });
await test("one-time sign-in returns to the player by itself", async () => {
  send({ type: "signin", url: "https://accounts.google.com/ServiceLogin?service=youtube" }); await page.waitForSelector("#go"); await sleep(500); await page.click("#go");
  await until("message", async () => (await page.textContent("#message h1")).includes("signed in")); await shot("signed-in"); events = []; await key("Enter"); await event("left"); send(video("fourth")); await plays("fourth"); ok(await v("signedIn"), "no cookie in the video");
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
