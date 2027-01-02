// The player screen: YouTube's embedded player, used through its IFrame API, with our controls beside it.
// Commands come from the app (playerlink.h) as server-sent events, and events go back with POST /event.
"use strict";
const $ = (id) => document.getElementById(id);
const post = (event) => fetch("/event", { method: "POST", body: JSON.stringify(event), keepalive: true }).catch(() => {});
const clock = (s) => {
  s = Math.max(0, Math.floor(s || 0));
  const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, two = (n) => String(n).padStart(2, "0");
  return (h ? h + ":" + two(m) : m) + ":" + two(s % 60);
};

let player = null, ready = false, api = null;
let video = null; // what the app asked for: {id, title, by, start, live, hasNext, captions}
let captions = false, speed = 1, hideAt = 0, seekTo = null, seekTimer = 0, reported = 0, failTimer = 0, lent = false;

// ---- YouTube's player ----

function loadApi() {
  return api ||= new Promise((done, fail) => {
    window.onYouTubeIframeAPIReady = done;
    const s = document.createElement("script");
    s.src = PLAYER_API;
    s.onerror = () => { api = null; s.remove(); fail(); };
    document.head.append(s);
  });
}

// A new player for every video: captions can only be chosen when it is made.
async function play(v, start = v.start || 0, again = false) {
  stop(); // first: it reports how far the previous video got
  const mine = (video = v);
  if (!again) remember(start); // a video that crashes the page at once is not tried for ever
  document.body.classList.remove("message");
  $("title").textContent = v.title || "";
  $("by").textContent = v.by || "";
  panel(false);
  draw();
  clearTimeout(failTimer);
  failTimer = setTimeout(() => video === mine && !ready && failed("offline"), 25000);
  try { await loadApi(); } catch { return video === mine && failed("offline"); }
  if (video !== mine) return;
  const place = document.createElement("div");
  $("stage").replaceChildren(place);
  player = new YT.Player(place, {
    videoId: v.id, width: "100%", height: "100%",
    playerVars: { autoplay: 1, controls: 0, disablekb: 1, fs: 0, rel: 0, playsinline: 1, iv_load_policy: 3, start: Math.floor(start), origin: location.origin, ...(captions ? { cc_load_policy: 1 } : {}) },
    events: {
      onReady: (e) => { if (video !== mine) return; ready = true; clearTimeout(failTimer); e.target.setPlaybackRate(speed); e.target.playVideo(); draw(); },
      onStateChange: (e) => video === mine && state(e.data),
      onError: (e) => video === mine && failed(e.data),
    },
  });
}
function stop() {
  report();
  clearTimeout(failTimer);
  clearTimeout(seekTimer);
  sessionStorage.removeItem("video");
  lent = false; // the frame that had the pointer goes away
  if (player) { try { player.destroy(); } catch {} }
  player = null; ready = false; seekTo = null;
  $("stage").replaceChildren();
}
function state(s) {
  if (s === YT.PlayerState.ENDED) { report(true); post({ type: "ended" }); }
  if (s === YT.PlayerState.PAUSED) report();
  if (s === YT.PlayerState.PLAYING && document.body.classList.contains("panel")) hideAt = Date.now() + 5000;
  draw();
}
const playing = () => ready && [YT.PlayerState.PLAYING, YT.PlayerState.BUFFERING].includes(player.getPlayerState());
const at = () => (ready && player.getCurrentTime && player.getCurrentTime()) || 0;
const length = () => (ready && player.getDuration && player.getDuration()) || 0;
function report(ended = false) {
  if (!ready || !video || !length()) return;
  reported = Date.now();
  if (!ended) remember(at());
  post({ type: "progress", id: video.id, position: ended ? 0 : at(), duration: length(), ended });
}
const remember = (start) => sessionStorage.setItem("video", JSON.stringify({ ...video, start, captions }));
function toggle() { if (ready) playing() ? player.pauseVideo() : player.playVideo(); }

// Several presses become one jump.
function skip(seconds) {
  if (!ready || (video.live && !length())) return;
  seekTo = Math.min(Math.max(0, length() - 1), Math.max(0, (seekTo ?? at()) + seconds));
  clearTimeout(seekTimer);
  seekTimer = setTimeout(() => { if (ready) player.seekTo(seekTo, true); setTimeout(() => { seekTo = null; }, 600); }, 350);
  panel(true);
  draw();
}

// ---- Our controls ----

const ICON = { play: "\ue3d0", pause: "\ue39e", cc: "\ue1a4", speed: "\ue628", next: "\ue5a6", back: "\ue5a4", rewind: "\ue6a8", forward: "\ue6a6", pointer: "\ue7c8" };
const BUTTONS = [
  { id: "play", icon: () => (playing() ? "pause" : "play"), label: () => (playing() ? "Pause" : "Play"), run: toggle },
  { id: "rewind", icon: () => "rewind", label: () => "10 s", run: () => skip(-10) },
  { id: "forward", icon: () => "forward", label: () => "10 s", run: () => skip(10) },
  { id: "restart", icon: () => "back", label: () => "From the start", run: () => { if (ready) { player.seekTo(0, true); player.playVideo(); } } },
  { id: "next", icon: () => "next", label: () => "Next", show: () => video && video.hasNext, run: () => { report(); post({ type: "next" }); } },
  { id: "cc", icon: () => "cc", label: () => (captions ? "Captions on" : "Captions off"), run: () => { captions = !captions; post({ type: "captions", on: captions }); const t = at(); play(video, t).then(() => { panel(true); focus("cc"); }); } },
  { id: "speed", icon: () => "speed", label: () => speed + "×", show: () => video && !video.live, run: () => { const all = [1, 1.25, 1.5, 2, 0.5, 0.75]; speed = all[(all.indexOf(speed) + 1) % all.length]; if (ready) player.setPlaybackRate(speed); } },
  { id: "pointer", icon: () => "pointer", label: () => "Pointer", run: pointer },
];
for (const b of BUTTONS) {
  const el = (b.el = document.createElement("button"));
  el.append(document.createElement("i"), document.createElement("span"));
  el.onclick = () => { b.run(); draw(); };
  el.onmousemove = () => el.focus();
  $("buttons").append(el);
}
const focus = (id) => BUTTONS.find((b) => b.id === id).el.focus();
function draw() {
  for (const b of BUTTONS) {
    b.el.hidden = b.show ? !b.show() : false;
    b.el.firstChild.textContent = ICON[b.icon()];
    b.el.lastChild.textContent = b.label();
  }
  const t = seekTo ?? at(), d = length();
  $("at").textContent = video && video.live ? "Live" : clock(t);
  $("length").textContent = video && video.live ? "" : clock(d);
  $("done").style.width = (d ? Math.min(100, (100 * t) / d) : 0) + "%";
}
function panel(on) {
  const was = document.body.classList.contains("panel");
  document.body.classList.toggle("panel", on);
  hideAt = Date.now() + 5000;
  if (on && !was) focus("play");
  if (!on && document.activeElement) document.activeElement.blur();
}
// YouTube's own buttons inside the video, such as "Skip" on an advert, need a pointer: the remote navigation lends one
// (webnav/own.js). An air mouse can simply click them.
function pointer() {
  const frame = $("stage").querySelector("iframe");
  if (!frame) return;
  panel(false);
  window.postMessage({ tv: "pointer" }, location.origin);
}

function message(title, text, buttons) {
  document.body.classList.add("message");
  const [h, p, row] = $("message").children;
  h.textContent = title; p.textContent = text;
  row.replaceChildren(...buttons.map(([label, run]) => { const b = document.createElement("button"); b.textContent = label; b.onclick = run; b.onmousemove = () => b.focus(); return b; }));
  row.firstChild.focus();
}
const leave = () => { const v = video; stop(); video = null; panel(false); post({ type: "left", id: v && v.id }); };
function failed(code) {
  const v = video, more = v.hasNext ? [["Play the next one", () => post({ type: "next" })]] : [];
  stop();
  clearTimeout(failTimer);
  if (code === "offline") return message("YouTube can't be reached", "Check the TV's internet connection, then try again.", [["Try again", () => play(v)], ["Go back", leave]]);
  const website = ["Open on YouTube's website", () => { post({ type: "website", id: v.id }); }];
  if (code === 101 || code === 150) return message("The owner only allows this on YouTube itself", "You can open it on YouTube's website.", [website, ...more, ["Go back", leave]]);
  if (code === 100) return message("This video isn't available", "It was removed or is private.", [...more, ["Go back", leave]]);
  message("This video can't be played here", `YouTube answered with error ${code}.`, [["Try again", () => play(v)], website, ...more, ["Go back", leave]]);
}

// ---- Keys ----

const KEYS = { Enter: "ok", Escape: "back", BrowserBack: "back", GoBack: "back", ArrowLeft: "left", ArrowRight: "right", ArrowUp: "up", ArrowDown: "down", ContextMenu: "menu", " ": "playpause",
  MediaPlayPause: "playpause", MediaPlay: "playpause", MediaPause: "playpause", MediaStop: "stop", MediaFastForward: "ff", MediaRewind: "rw", MediaTrackNext: "next", MediaTrackPrevious: "previous" };
addEventListener("keydown", (e) => {
  const key = KEYS[e.key] || KEYS[e.code];
  if (!key) return;
  e.preventDefault();
  document.body.classList.remove("mouse");
  const shown = document.body.classList.contains("panel"), said = document.body.classList.contains("message");
  const row = [...document.querySelectorAll(said ? "#message button" : "#buttons button:not([hidden])")], i = row.indexOf(document.activeElement);
  const once = (f) => { if (!e.repeat) f(); };
  hideAt = Date.now() + 5000;
  if (key === "left" || key === "right") {
    const way = key === "right" ? 1 : -1;
    if (said || (shown && seekTo === null)) { const to = row[Math.min(row.length - 1, Math.max(0, i + way))]; if (to) to.focus(); }
    else skip(10 * way);
  } else if (key === "ok") once(() => { if (i >= 0 && (shown || said)) row[i].click(); else if (!said) { panel(true); toggle(); } });
  else if (key === "up" || key === "down") { if (!said) panel(key === "down" || !shown); }
  else if (key === "back") once(() => { if (shown && !said) panel(false); else leave(); });
  else if (said) return;
  else if (key === "playpause") once(() => { toggle(); panel(true); });
  else if (key === "stop") once(leave);
  else if (key === "ff" || key === "rw") skip(key === "ff" ? 30 : -30);
  else if (key === "next") once(() => { if (video && video.hasNext) { report(); post({ type: "next" }); } });
  else if (key === "previous") once(() => { if (ready) player.seekTo(0, true); });
  else if (key === "menu") once(pointer);
});
addEventListener("mousemove", (e) => { if (e.movementX || e.movementY) { document.body.classList.add("mouse"); if (video && !document.body.classList.contains("message")) { if (!document.body.classList.contains("panel")) panel(true); hideAt = Date.now() + 5000; } } });
// A click in the video gives it the keys; take them back, unless the pointer was asked for.
addEventListener("blur", () => setTimeout(() => { if (!lent && document.activeElement && document.activeElement.localName === "iframe") { document.activeElement.blur(); window.focus(); } }, 50));
addEventListener("message", (e) => {
  if (e.source !== window || !e.data) return;
  if (e.data.tv === "lent") lent = true;
  // The video's frame keeps the mouse to itself; own.js tells when it moves there.
  if (e.data.tv === "mouse" && !lent && video && !document.body.classList.contains("message")) { if (document.body.classList.contains("panel")) hideAt = Date.now() + 5000; else panel(true); }
  // The H.264 choice was made after this video's frame had loaded: load it again.
  if (e.data.tv === "codecs" && video && player) play(video, at() || video.start || 0);
  if (e.data.tv === "returned") { lent = false; if (document.activeElement) document.activeElement.blur(); window.focus(); }
});
setInterval(() => {
  if (document.body.classList.contains("panel")) { draw(); if (playing() && Date.now() > hideAt) panel(false); }
  if (playing() && Date.now() - reported > 5000) report();
}, 250);

// ---- The app ----

const commands = new EventSource("/commands");
let lost = 0, told = false;
commands.onopen = () => { clearTimeout(lost); lost = 0; };
// A page that was loaded again: after a crash it goes on with the video, after signing in it returns to the app.
const before = sessionStorage.getItem("video"), signing = sessionStorage.getItem("signing");
sessionStorage.clear();
if (location.hash === "#signed-in") {
  history.replaceState(null, "", "/");
  message("The player is signed in", "Videos now play with this YouTube account. If it has Premium, they play without adverts.", [["Done", leave]]);
} else setTimeout(() => { if (told) return; if (before && !signing) { const v = JSON.parse(before); captions = v.captions; play(v, v.start, true); } else leave(); }, signing ? 300 : 3000);
addEventListener("pageshow", (e) => { if (e.persisted) location.reload(); });
// Without the app there is nothing to go back to: close.
commands.onerror = () => { lost ||= setTimeout(() => window.postMessage({ tv: "exit" }, location.origin), 6000); };
commands.onmessage = (e) => {
  const c = JSON.parse(e.data);
  told = true;
  if (c.type === "play") { captions = !!c.video.captions; play(c.video); }
  else if (c.type === "stop") { stop(); video = null; }
  else if (c.type === "signin") {
    stop();
    video = null;
    sessionStorage.setItem("signing", "1");
    window.postMessage({ tv: "signin" }, location.origin); // own.js brings us back here afterwards
    setTimeout(() => { location.href = c.url; }, 200);
  }
};
