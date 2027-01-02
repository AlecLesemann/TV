// Back and exit, focus hand-over between frames, the offline page, and recovery of dead pages.
importScripts("rules.js");

const pending = new Map(); // tab id -> how the next frame should take over
const silent = new Map(); // tab id -> pings missed in a row
const reloaded = new Set(); // tabs that were loaded again for codecs.js
const OFFLINE = chrome.runtime.getURL("offline.html");

async function goBack(tab) {
  try {
    await chrome.tabs.goBack(tab.id);
  } catch (_) {
    // No history left: leave the app. Closing the last window ends the browser, and the TV returns home.
    await chrome.tabs.remove(tab.id);
  }
}

// See codecs.js. The registration persists, so it covers every page load after the first.
async function chooseCodecs({ h264, vp9, height, own }, tabId) {
  // The browser of our own player also visits YouTube's site, to sign in: that visit must not choose for the player.
  if (own) await chrome.storage.session.set({ player: true });
  else if ((await chrome.storage.session.get("player")).player) return;
  // Up to 1080p, H.264 costs less even without hardware support.
  // Our own player asks only for what the PC's hardware gains by, and no longer once a video has failed: hiding codecs also
  // changes what YouTube sees of the browser.
  const light = own ? h264 && !vp9 && !(await chrome.storage.session.get("plain")).plain : !vp9 && (h264 || height <= 1100);
  const on = (await chrome.scripting.getRegisteredContentScripts({ ids: ["codecs"] })).length > 0;
  if (light && !on) {
    const matches = TVRules.lightCodecSites.map((s) => `*://*.${s}/*`);
    await chrome.scripting.registerContentScripts([{ id: "codecs", js: ["codecs.js"], matches, allFrames: true, runAt: "document_start", world: "MAIN" }]);
  } else if (!light && on) await chrome.scripting.unregisterContentScripts({ ids: ["codecs"] });
  if (!light || reloaded.has(tabId)) return;
  // Our own page loads the video in a frame: only that has to load again, and only if it came before the script.
  if (own) return void (on || chrome.tabs.sendMessage(tabId, { type: "codecs" }, { frameId: 0 }).catch(() => {}));
  // The first page often loads before the script can apply, and these sites never load another: load it again.
  const [{ result: untouched }] = await chrome.scripting.executeScript({
    target: { tabId }, world: "MAIN", func: () => Function.prototype.toString.call(MediaSource.isTypeSupported).includes("[native code]"),
  });
  reloaded.add(tabId);
  if (untouched) await chrome.tabs.reload(tabId);
}

chrome.runtime.onMessage.addListener((msg, sender, reply) => {
  const tab = sender.tab;
  if (!tab) return;
  const ownPage = (tab.url || "").startsWith(TVRules.ownPage + "/");
  // Back in the frame of our own page returns the keys to that page.
  if (ownPage && sender.frameId && (msg.type === "back" || msg.type === "leave")) {
    chrome.tabs.sendMessage(tab.id, { type: "inactive" }, { frameId: sender.frameId }).catch(() => {});
    chrome.tabs.sendMessage(tab.id, { type: "childLeft" }, { frameId: 0 }).catch(() => {});
  } else if (msg.type === "back") goBack(tab);
  else if (msg.type === "nomenu" || msg.type === "moved" || msg.type === "menu-step") { if (ownPage) chrome.tabs.sendMessage(tab.id, msg, { frameId: 0 }).catch(() => {}); }
  else if (msg.type === "wake" || msg.type === "menu") { if (ownPage) chrome.tabs.sendMessage(tab.id, msg).catch(() => {}); } // to every frame
  else if (msg.type === "wheel") { if (ownPage) chrome.tabs.sendMessage(tab.id, msg, { frameId: 0 }).catch(() => {}); }
  else if (msg.type === "plain") { if (ownPage) chrome.storage.session.set({ plain: true }).then(() => chrome.scripting.unregisterContentScripts({ ids: ["codecs"] })).catch(() => {}); }
  else if (msg.type === "signin") { if (ownPage) chrome.storage.session.set({ signin: tab.id }); }
  else if (msg.type === "exit") chrome.tabs.remove(tab.id);
  else if (msg.type === "codecs") chooseCodecs(msg, tab.id).catch(console.error);
  else if (msg.type === "enter") pending.set(tab.id, msg);
  else if (msg.type === "claim") {
    reply(pending.get(tab.id) || null);
    pending.delete(tab.id);
  } else if (msg.type === "leave") {
    chrome.webNavigation.getFrame({ tabId: tab.id, frameId: sender.frameId }).then((frame) => {
      if (!frame || frame.parentFrameId < 0) return;
      chrome.tabs.sendMessage(tab.id, { type: "inactive" }, { frameId: sender.frameId }).catch(() => {});
      chrome.tabs.sendMessage(tab.id, { type: "childLeft", dir: msg.dir }, { frameId: frame.parentFrameId }).catch(() => {});
    });
  }
});

chrome.webNavigation.onCommitted.addListener(({ tabId, frameId, url }) => {
  if (frameId !== 0 || !/^https?:/.test(url)) return;
  silent.delete(tabId);
});

// Signing in to the TV's own player ends on YouTube's front page: return to the player from there.
chrome.webNavigation.onCompleted.addListener(async ({ tabId, frameId, url }) => {
  if (frameId !== 0) return;
  const ours = url.startsWith(TVRules.ownPage + "/"), there = /^https:\/\/www\.youtube\.com\/(?!signin)/.test(url);
  if (!ours && !there) return;
  if ((await chrome.storage.session.get("signin")).signin !== tabId) return;
  await chrome.storage.session.remove("signin");
  if (there) chrome.tabs.update(tabId, { url: TVRules.ownPage + "/#signed-in" });
});

// Why a video in our own player failed: the status and server of requests that went wrong, never their full address.
const failing = (d) => {
  if (d.tabId < 0 || (d.statusCode && d.statusCode < 400) || /ERR_ABORTED|ERR_BLOCKED_BY/.test(d.error || "")) return;
  chrome.tabs.get(d.tabId).then((tab) => {
    if (!(tab.url || "").startsWith(TVRules.ownPage + "/")) return;
    const u = new URL(d.url);
    chrome.tabs.sendMessage(d.tabId, { type: "request", what: `${d.statusCode || d.error} ${u.hostname.split(".").slice(-2).join(".")}/${u.pathname.split("/")[1]}` }, { frameId: 0 });
  }).catch(() => {});
};
const servers = { urls: ["https://*.googlevideo.com/*", "https://*.youtube.com/*", "https://*.googleapis.com/*", "https://*.google.com/*"] };
chrome.webRequest.onCompleted.addListener(failing, servers);
chrome.webRequest.onErrorOccurred.addListener(failing, servers);

// Pages can load before the browser has started us, always so for the first page of a new profile. Look after every
// load, and a few times after each start, because a page can also slip in between.
async function catchUp(tabId, url) {
  if (!/^https?:/.test(url || "")) return;
  try {
    const frames = await chrome.scripting.executeScript({ target: { tabId, allFrames: true }, func: () => !!globalThis.__tvnav });
    const frameIds = frames.filter((f) => !f.result).map((f) => f.frameId);
    const files = chrome.runtime.getManifest().content_scripts[0].js;
    if (frameIds.length) await chrome.scripting.executeScript({ target: { tabId, frameIds }, files });
  } catch (e) {
    // Scripts cannot enter Chrome's error page, so a refusal means that the page did not load.
    if (/error page/i.test(e.message)) showOffline(tabId, url, "");
  }
}
async function catchUpAll() {
  for (const tab of await chrome.tabs.query({})) catchUp(tab.id, tab.url);
}
for (const wait of [0, 500, 1500, 4000]) setTimeout(catchUpAll, wait);
chrome.webNavigation.onCompleted.addListener(({ tabId, frameId, url }) => { if (frameId === 0) catchUp(tabId, url); });
chrome.runtime.onStartup.addListener(() => {}); // makes the browser start us at once

// Chrome's own error page ignores the remote, so show ours.
function showOffline(tabId, url, error) {
  chrome.tabs.update(tabId, { url: `${OFFLINE}?${new URLSearchParams({ url, error })}` }).catch(() => {});
}
chrome.webNavigation.onErrorOccurred.addListener(({ tabId, frameId, url, error }) => {
  if (frameId !== 0 || !/^https?:/.test(url) || /ERR_ABORTED|ERR_BLOCKED_BY_CLIENT/.test(error)) return;
  showOffline(tabId, url, error);
});

// Recovery of pages. Each page holds a port open: when it closes without a new page taking over, the page's process
// has died, and Chrome shows an error that a remote cannot dismiss. The timer catches pages that hang instead.
async function alive(tabId) {
  const answer = await Promise.race([
    chrome.tabs.sendMessage(tabId, { type: "ping" }, { frameId: 0 }).catch(() => null),
    new Promise((done) => setTimeout(done, 5000, null)),
  ]);
  return answer === "ok";
}
chrome.runtime.onConnect.addListener((port) => {
  const tabId = port.sender.tab && port.sender.tab.id;
  if (!tabId) return;
  port.onDisconnect.addListener(() => setTimeout(async () => {
    if (await alive(tabId)) return;
    await new Promise((done) => setTimeout(done, 3000)); // a slow page may still be on its way
    const tab = await chrome.tabs.get(tabId).catch(() => null);
    if (tab && /^https?:/.test(tab.url || "") && !(await alive(tabId))) chrome.tabs.reload(tabId);
  }, 1500));
});
chrome.alarms.create("check", { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener(async () => {
  for (const tab of await chrome.tabs.query({})) {
    if (tab.status === "loading" || !/^https?:/.test(tab.url || "")) continue;
    const missed = (await alive(tab.id)) ? 0 : (silent.get(tab.id) || 0) + 1;
    silent.set(tab.id, missed % 2);
    if (missed >= 2) chrome.tabs.reload(tab.id);
  }
});
