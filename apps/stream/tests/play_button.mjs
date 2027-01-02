// The remote's helper on a title page that appears late: it begins at the play button, by its words.
// node play_button.mjs     needs playwright
import { createRequire } from "node:module"; import fs from "node:fs"; import os from "node:os"; import path from "node:path"; import { fileURLToPath } from "node:url"; import http from "node:http";
const { chromium } = createRequire(import.meta.url)("playwright");
const nav = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../../services/appd/webnav"), tmp = fs.mkdtempSync(path.join(os.tmpdir(), "play-"));
const page = (items) => `<!doctype html><body style="background:#111"><nav><a href="#h">Home</a> <a href="#w">Watchlist</a></nav><main></main><script>setTimeout(()=>{document.querySelector("main").innerHTML=${JSON.stringify(items.map((i) => `<button style="width:300px;height:80px" ${i[1] ? `aria-label="${i[1]}"` : ""}>${i[0]}</button>`).join(" "))}},900)</script>`;
const pages = { "/en": [["Watch the trailer"], ["Add"], ["Play S1 E1"], ["Episode 1"]], "/icon": [["+", "Add to list"], ["▶", "Resume episode 3"]], "/fr": [["Bande-annonce"], ["Lecture"]], "/none": [["One"], ["Two"]] };
const want = { "/en": "Play S1 E1", "/icon": "▶", "/fr": "Lecture", "/none": "One" };
const site = http.createServer((q, r) => { r.setHeader("content-type", "text/html; charset=utf-8"); r.end(page(pages[q.url] || [])); }).listen(0);
const ctx = await chromium.launchPersistentContext(tmp, { channel: "chromium", headless: true, viewport: { width: 1280, height: 720 }, args: [`--disable-extensions-except=${nav}`, `--load-extension=${nav}`] });
let failed = 0;
for (const at of Object.keys(pages)) {
  const p = await ctx.newPage(); await p.goto(`http://title.localhost:${site.address().port}${at}`); await p.waitForTimeout(3000);
  const got = await p.evaluate(() => document.activeElement.textContent); const ok = got === want[at]; failed += !ok;
  console.log(ok ? "ok  " : "FAIL", at, got.slice(0, 40)); await p.close();
}
await ctx.close(); site.close(); site.closeAllConnections(); fs.rmSync(tmp, { recursive: true, force: true }); process.exit(failed ? 1 : 0);
