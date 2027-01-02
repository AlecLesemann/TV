// The TV's own player page (apps/youtube/player) handles the remote itself, so the navigation in content.js stays out of
// it. This part keeps what background.js expects of every page, and lends the pointer to the video's frame on request.
(() => {
  "use strict";
  // In the video's frame: our page cannot see the mouse wheel there, so tell it.
  if (window !== window.top && location.ancestorOrigins[0] === TVRules.ownPage && !globalThis.__tvnav) {
    let said = 0;
    addEventListener("wheel", (e) => {
      if (!e.isTrusted || !e.deltaY || Date.now() - said < 100) return;
      said = Date.now();
      chrome.runtime.sendMessage({ type: "wheel", down: e.deltaY > 0 }).catch(() => {});
    }, { capture: true, passive: true });

    // Whether the picture moves, and how well, for the page's watch over videos that stop loading.
    let last = -1;
    setInterval(() => {
      const v = [...document.querySelectorAll("video")].find((v) => v.readyState > 0) || document.querySelector("video");
      if (!v) return;
      const moving = !v.paused && v.currentTime !== last, q = v.getVideoPlaybackQuality();
      last = v.currentTime;
      const ahead = v.buffered.length ? Math.max(0, v.buffered.end(v.buffered.length - 1) - v.currentTime) : 0;
      chrome.runtime.sendMessage({ type: "moved", stats: { moving, size: `${v.videoWidth}x${v.videoHeight}`, buffer: Math.round(ahead), dropped: q.droppedVideoFrames, frames: q.totalVideoFrames, ready: v.readyState, network: v.networkState, error: v.error ? `${v.error.code} ${v.error.message}` : "", advert: !!document.querySelector(".ad-showing"), signedIn: /(^|; )(__Secure-3PAPISID|SAPISID)=/.test(document.cookie), line: navigator.connection ? navigator.connection.downlink : 0 } }).catch(() => {});
    }, 2000);

    // YouTube's settings menu by remote: the viewer's keys press its own entries, nothing is chosen for them.
    const KEYS = { ArrowUp: "up", ArrowDown: "down", Enter: "ok", ArrowRight: "ok", Escape: "back", BrowserBack: "back", GoBack: "back", ArrowLeft: "back", ContextMenu: "back" };
    const tell = (type) => chrome.runtime.sendMessage({ type }).catch(() => {});
    const seen = (e) => e.getClientRects().length > 0 && e.checkVisibility({ opacityProperty: true, visibilityProperty: true });
    const gear = () => document.querySelector(".ytp-settings-button");
    const items = () => [...document.querySelectorAll(".ytp-settings-menu .ytp-menuitem")].filter(seen);
    let on = false, current = null, old = "", timer = 0;
    const mark = (e) => {
      if (current) current.style.outline = old;
      current = e || null;
      if (!e) return;
      old = e.style.outline;
      e.style.outline = "0.2em solid #fff";
      e.scrollIntoView({ block: "nearest" });
      e.focus({ preventScroll: true });
    };
    const close = () => { if (!on) return; on = false; clearInterval(timer); mark(null); if (items().length && gear()) gear().click(); tell("back"); };
    const soon = async (f, ms = 1500) => { for (const end = Date.now() + ms; Date.now() < end; await new Promise((d) => setTimeout(d, 50))) { const v = f(); if (v) return v; } return null; };
    const settle = () => { if (on && (!current || !current.isConnected || !seen(current))) { const all = items(); if (all.length) mark(all.find((e) => e.getAttribute("aria-checked") === "true") || all[0]); } };
    chrome.runtime.onMessage.addListener(async (msg) => {
      if (msg.type !== "menu" || on) return;
      if (!items().length && gear()) gear().click();
      if (!(await soon(() => items().length))) return void tell("nomenu");
      on = true;
      window.focus();
      // The entry for quality is the one that says "1080p" or the like, in every language.
      const entry = items().find((e) => /\b\d{3,4}p/.test(e.textContent) && e.getAttribute("role") !== "menuitemradio");
      if (entry) { entry.click(); await soon(() => !entry.isConnected || !seen(entry), 800); }
      settle();
      let gone = 0;
      timer = setInterval(() => { settle(); gone = items().length ? 0 : gone + 1; if (gone > 2) close(); }, 150); // it closes itself after a choice
    });
    addEventListener("keydown", (e) => {
      const key = KEYS[e.key];
      if (!on || !e.isTrusted || !key) return;
      e.preventDefault();
      e.stopImmediatePropagation();
      const all = items(), i = all.indexOf(current);
      if (key === "up" || key === "down") { const to = all[Math.min(all.length - 1, Math.max(0, i + (key === "down" ? 1 : -1)))]; if (to) mark(to); }
      else if (e.repeat) return;
      else if (key === "ok") { if (current) { const c = current; c.click(); setTimeout(settle, 300); } }
      else {
        const up = [...document.querySelectorAll(".ytp-settings-menu .ytp-panel-back-button")].find(seen);
        if (up) { mark(null); up.click(); setTimeout(settle, 300); } else close();
      }
    }, true);
  }
  if (globalThis.__tvnav || window !== window.top || location.origin !== TVRules.ownPage) return;
  globalThis.__tvnav = true;
  const send = (msg) => chrome.runtime.sendMessage(msg).catch(() => undefined);
  addEventListener("message", (e) => {
    if (e.source !== window || !e.data) return;
    if (e.data.tv === "exit") send({ type: "exit" });
    if (e.data.tv === "wake") send({ type: "wake" });
    if (e.data.tv === "menu") {
      const frame = document.querySelector("iframe");
      if (frame) { frame.focus(); frame.contentWindow.focus(); send({ type: "menu" }); }
    }
    if (e.data.tv === "plain") send({ type: "plain" });
    if (e.data.tv === "signin") send({ type: "signin" });
    if (e.data.tv === "pointer") {
      const frame = document.querySelector("iframe");
      if (!frame) return;
      window.postMessage({ tv: "lent" }, location.origin);
      send({ type: "enter", mode: "pointer", x: frame.clientWidth / 2, y: frame.clientHeight / 2 }).then(() => { frame.focus(); frame.contentWindow.focus(); });
    }
  });
  chrome.runtime.onMessage.addListener((msg, _sender, reply) => {
    if (msg.type === "ping") reply("ok");
    else if (msg.type === "wheel" || msg.type === "codecs" || msg.type === "nomenu" || msg.type === "moved" || msg.type === "request") window.postMessage({ tv: msg.type, down: msg.down, stats: msg.stats, what: msg.what }, location.origin);
    else if (msg.type === "childLeft") window.postMessage({ tv: "returned" }, location.origin);
  });
  const connect = () => { try { chrome.runtime.connect().onDisconnect.addListener(() => setTimeout(connect, 1000)); } catch (_) { /* the extension was updated */ } };
  connect();
  const efficient = async (codec) => (await navigator.mediaCapabilities.decodingInfo({ type: "media-source", video: { contentType: `video/mp4; codecs="${codec}"`, width: 1920, height: 1080, bitrate: 6e6, framerate: 60 } })).powerEfficient;
  Promise.all([efficient("avc1.64002a"), efficient("vp09.00.41.08")]).then(([h264, vp9]) => send({ type: "codecs", h264, vp9, height: innerHeight * devicePixelRatio, own: true }));
})();
