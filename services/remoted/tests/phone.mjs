// The phone's half of the test: a real browser with a phone's screen. See tv.py. Usage: node phone.mjs OUT_DIR
import { createRequire } from "node:module";
import fs from "node:fs";
const { chromium, devices } = createRequire("/")("playwright");
const out = process.argv[2], sleep = (t) => new Promise((r) => setTimeout(r, t));
const until = async (n) => { for (let i = 0; i < 600; i++) { if (fs.existsSync(`${out}/${n}`)) return fs.readFileSync(`${out}/${n}`, "utf8"); await sleep(100); } throw new Error("the TV never said " + n); };
const tell = (n) => fs.writeFileSync(`${out}/${n}`, "");
const b = await chromium.launch({ args: ["--no-proxy-server"] });
try {
  const c = await b.newContext({ ...devices["Pixel 7"] }), p = await c.newPage(), wire = [];
  p.on("console", (m) => console.log("page:", m.text()));
  p.on("pageerror", (e) => { console.log("page error:", e); process.exitCode = 1; });
  p.on("request", (r) => wire.push(r.url() + (r.postData() || "")));
  const url = await until("url"), code = url.split("#")[1];
  // A wrong code first: it must not use up the right one.
  await p.goto(url.split("#")[0]);
  await p.screenshot({ path: `${out}/page-pair.png` });
  await p.fill("#code", "0000 0000 0000 0000"); await p.click(".wide");
  await p.waitForFunction(() => document.getElementById("note").textContent.includes("isn't right"));
  await p.goto(url);
  await p.waitForSelector("#remote:not([hidden])");
  tell("paired");
  await p.screenshot({ path: `${out}/page-remote.png` });
  const press = async (k, hold = 30) => { const r = await p.locator(`[data-key=${k}]`).boundingBox(); await p.mouse.move(r.x + r.width / 2, r.y + r.height / 2); await p.mouse.down(); await sleep(hold); await p.mouse.up(); await sleep(60); };
  await until("type");
  await press("up"); await press("ok"); await press("ok", 800); await press("home"); await press("volume_up"); await press("down", 1100);
  await p.click("#typing");
  await p.locator("#text").pressSequentially(" Asa & cx", { delay: 15 });
  await p.fill("#text", " Åsa & co"); // as autocorrect does
  await sleep(300);
  await p.screenshot({ path: `${out}/page-typing.png` });
  tell("typed"); await until("submit");
  await p.press("#text", "Enter"); await sleep(400); tell("submitted");
  await until("more");
  await p.click("[data-sheet=apps]"); await p.waitForSelector("#grid button"); await p.screenshot({ path: `${out}/page-apps.png` }); await p.click("#grid button"); await p.waitForSelector("#remote:not([hidden])");
  await p.click("[data-sheet=link]"); await p.fill("#address", "https://youtu.be/dQw4w9WgXcQ?si=1"); await p.screenshot({ path: `${out}/page-link.png` }); await p.click("#link button"); await p.waitForSelector("#remote:not([hidden])");
  await p.click("[data-sheet=photo]"); await p.screenshot({ path: `${out}/page-photo.png` });
  const before = Date.now(); await p.setInputFiles("#file", `${out}/phone-paired.png`); await p.waitForSelector("#remote:not([hidden])"); console.log("photo sent in", Date.now() - before, "ms");
  await p.click("[data-sheet=lists]"); await p.waitForSelector("#names button"); await p.fill("#line", "Milk & bread"); await p.press("#line", "Enter"); await p.waitForSelector("#lines li"); await p.screenshot({ path: `${out}/page-lists.png` }); await p.click("#close");
  tell("mored");
  await until("restarted");
  await press("left"); await sleep(500);
  if (await p.locator("#note").isVisible()) throw new Error("after the restart: " + await p.locator("#note").textContent());
  tell("again");
  await until("forgotten");
  await press("left");
  await p.waitForFunction(() => document.getElementById("note").textContent.includes("reach")); tell("refused");
  const all = wire.join("\n"), key = JSON.parse(await p.evaluate(() => localStorage.getItem("phone"))).key;
  for (const [what, s] of [["the code", code], ["the phone's key", key], ["typed text", "Asa"], ["a list's line", "Milk"], ["a link", "dQw4w"], ["a key's name", "volume_up"]])
    if (wire.slice(1).some((w) => !w.startsWith(url) && w.includes(s))) { console.log("FAIL", what, "went over the network"); process.exitCode = 1; }
  console.log("phone done,", wire.length, "requests,", all.length, "bytes");
} finally { await b.close(); }
