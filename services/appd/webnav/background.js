// Back and exit, focus hand-over between frames, page zoom, the offline page, and recovery of dead pages.
importScripts("rules.js");

const pending = new Map(); // tab id -> how the next frame should take over
const silent = new Map(); // tab id -> pings missed in a row
const OFFLINE = chrome.runtime.getURL("offline.html");

async function goBack(tab) {
  try {
    await chrome.tabs.goBack(tab.id);
  } catch (_) {
    // No history left: leave the app. Closing the last window ends the browser, and the TV returns home.
    await chrome.tabs.remove(tab.id);
  }
}

chrome.runtime.onMessage.addListener((msg, sender, reply) => {
  const tab = sender.tab;
  if (!tab) return;
  if (msg.type === "back") goBack(tab);
  else if (msg.type === "exit") chrome.tabs.remove(tab.id);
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

async function setZoom(tabId, url) {
  const { zoom } = TVRules(new URL(url).hostname);
  try {
    if (Math.abs((await chrome.tabs.getZoom(tabId)) - zoom) > 0.01) await chrome.tabs.setZoom(tabId, zoom);
  } catch (_) {
    // The tab closed meanwhile.
  }
}

chrome.webNavigation.onCommitted.addListener(({ tabId, frameId, url }) => {
  if (frameId !== 0 || !/^https?:/.test(url)) return;
  silent.delete(tabId);
  setZoom(tabId, url);
});

// The very first page of a new profile loads before the browser has installed us.
chrome.runtime.onInstalled.addListener(async () => {
  const files = chrome.runtime.getManifest().content_scripts[0].js;
  for (const tab of await chrome.tabs.query({})) {
    if (!/^https?:/.test(tab.url || "")) continue;
    chrome.scripting.executeScript({ target: { tabId: tab.id, allFrames: true }, files }).catch(() => {});
    setZoom(tab.id, tab.url);
  }
});

// Chrome's own error page ignores the remote, so show ours.
chrome.webNavigation.onErrorOccurred.addListener(({ tabId, frameId, url, error }) => {
  if (frameId !== 0 || !/^https?:/.test(url) || /ERR_ABORTED|ERR_BLOCKED_BY_CLIENT/.test(error)) return;
  chrome.tabs.update(tabId, { url: `${OFFLINE}?${new URLSearchParams({ url, error })}` }).catch(() => {});
});

// A page whose process died or hung answers no pings: reload it.
chrome.alarms.create("check", { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener(async () => {
  for (const tab of await chrome.tabs.query({ status: "complete" })) {
    if (!/^https?:/.test(tab.url || "")) continue;
    const answer = await Promise.race([
      chrome.tabs.sendMessage(tab.id, { type: "ping" }, { frameId: 0 }).catch(() => null),
      new Promise((done) => setTimeout(done, 5000, null)),
    ]);
    const missed = answer === "ok" ? 0 : (silent.get(tab.id) || 0) + 1;
    silent.set(tab.id, missed);
    if (missed >= 2) {
      silent.delete(tab.id);
      chrome.tabs.reload(tab.id);
    }
  }
});
