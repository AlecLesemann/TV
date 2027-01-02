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
let video = null; // what the app asked for: {id, title, by, channel, start, live, hasNext, hasPrevious, captions}
let captions = false, speed = 1, hideAt = 0, seekTo = null, seekTimer = 0, reported = 0, failTimer = 0, lent = false, quality = "";
// A video that stays still although it should play is loaded again once, then reported. own.js sees the picture move, also in
// adverts, which the API says nothing about.
let stall = 20000, movedAt = 0, moves = 0, retried = false, tickAt = 0, toldAt = 0, stats = null;
let breaking = null, requests = []; // failed requests, for the log
let lastAt = 0; // where the video was before it broke
let quiet = false; // the sound output does not work: play without it until the viewer leaves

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
async function play(v, start = v.start || 0, { again = false, keep = false } = {}) {
  stop(); // first: it reports how far the previous video got
  const mine = (video = v);
  if (!again) remember(start); // a video that crashes the page at once is not tried for ever
  document.body.classList.remove("message");
  document.documentElement.className = v.look || "";
  $("title").textContent = v.title || "";
  by();
  if (!keep) { panel(false); more(null); retried = false; }
  movedAt = Date.now(); moves = 0; stats = null; lastAt = start; breaking = null; requests = [];
  draw();
  clearTimeout(failTimer);
  failTimer = setTimeout(() => video === mine && !ready && failed("offline"), 25000);
  try { await loadApi(); } catch { return video === mine && failed("offline"); }
  if (video !== mine) return;
  const place = document.createElement("div");
  $("stage").replaceChildren(place);
  player = new YT.Player(place, {
    videoId: v.id, width: "100%", height: "100%",
    playerVars: { autoplay: 1, controls: 1, disablekb: 1, fs: 0, rel: 0, playsinline: 1, iv_load_policy: 3, start: Math.floor(start), origin: location.origin, ...(quiet ? { mute: 1 } : {}), ...(captions ? { cc_load_policy: 1 } : {}) },
    events: {
      onReady: (e) => { if (video !== mine) return; ready = true; clearTimeout(failTimer); e.target.setPlaybackRate(speed); e.target.playVideo(); draw(); },
      onStateChange: (e) => video === mine && state(e.data),
      onPlaybackQualityChange: (e) => { if (video !== mine) return; quality = e.data; post({ type: "quality", id: v.id, quality, screen: `${Math.round(innerWidth * devicePixelRatio)}x${Math.round(innerHeight * devicePixelRatio)}`, zone: Intl.DateTimeFormat().resolvedOptions().timeZone }); draw(); },
      onError: (e) => video === mine && (e.data === 5 ? broke(mine) : failed(e.data)),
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
  player = null; ready = false; seekTo = null; quality = "";
  $("stage").replaceChildren();
}
function state(s) {
  if (s === YT.PlayerState.ENDED) { report(true); post({ type: "ended" }); }
  if (s === YT.PlayerState.PAUSED) report();
  if (s === YT.PlayerState.PLAYING) hideAt = Date.now() + IDLE;
  draw();
}
const playing = () => ready && [YT.PlayerState.PLAYING, YT.PlayerState.BUFFERING].includes(player.getPlayerState());
const at = () => (ready && player.getCurrentTime && player.getCurrentTime()) || 0;
const length = () => (ready && player.getDuration && player.getDuration()) || 0;
function report(ended = false) {
  if (!ready || !video || !length()) return;
  reported = Date.now();
  if (!ended) remember(at());
  if (stats && Date.now() - toldAt > 60000) { toldAt = Date.now(); post({ type: "playing", quality, stats, requests }); } // for the log
  post({ type: "progress", id: video.id, position: ended ? 0 : at(), duration: length(), ended });
}
const remember = (start) => sessionStorage.setItem("video", JSON.stringify({ ...video, start, captions }));
// The bar over the video is YouTube's own. It shows itself when a mouse moves, which own.js imitates.
const wake = () => window.postMessage({ tv: "wake" }, location.origin);
function toggle() { if (ready) { playing() ? player.pauseVideo() : player.playVideo(); wake(); } }

// Several presses become one jump.
function skip(seconds) {
  if (!ready || (video.live && !length())) return;
  seekTo = Math.min(Math.max(0, length() - 1), Math.max(0, (seekTo ?? at()) + seconds));
  clearTimeout(seekTimer);
  seekTimer = setTimeout(() => { if (ready) player.seekTo(seekTo, true); setTimeout(() => { seekTo = null; }, 600); }, 350);
  wake();
  draw();
}

// ---- Our controls ----

const IDLE = 10000; // the panel leaves by itself after this long without a key, while the video plays
const ICON = { like: "\ue48e", comments: "\ue16e", play: "\ue3d0", pause: "\ue39e", cc: "\ue1a4", speed: "\ue628", next: "\ue5a6", back: "\ue5a4", pointer: "\ue7c8", user: "\ue4c2", info: "\ue2ce", quality: "\uea8e" };
// What YouTube calls its qualities. Its API only tells which one plays; choosing is left to the menu in its player.
const QUALITY = { highres: "8K", hd2880: "5K", hd2160: "4K", hd1440: "1440p", hd1080: "1080p", hd720: "720p", large: "480p", medium: "360p", small: "240p", tiny: "144p" };
// Left, middle and right.
const BUTTONS = [
  { id: "channel", at: 0, icon: () => "user", label: () => (video && video.channel) || "", show: () => !!(video && video.channel), run: () => { const id = video.id; stop(); video = null; panel(false); post({ type: "channel", id }); } },
  { id: "like", at: 0, icon: () => "like", label: () => "", name: "Like", on: () => !!(video && video.liked), run: like },
  { id: "comments", at: 0, icon: () => "comments", label: () => "", name: "Comments", run: () => comments(true) },
  { id: "about", at: 0, icon: () => "info", label: () => "Description", run: () => about(!document.body.classList.contains("about")) },
  { id: "previous", at: 1, icon: () => "back", label: () => "", name: "Previous", run: () => previous() },
  { id: "play", at: 1, icon: () => (playing() ? "pause" : "play"), label: () => (playing() ? "Pause" : "Play"), run: toggle },
  { id: "next", at: 1, icon: () => "next", label: () => "", name: "Next", show: () => !!(video && video.hasNext), run: () => { report(); post({ type: "next" }); } },
  { id: "cc", at: 2, icon: () => "cc", label: () => (captions ? "On" : "Off"), name: "Captions", run: () => { captions = !captions; post({ type: "captions", on: captions }); play(video, at(), { keep: true }); } },
  { id: "speed", at: 2, icon: () => "speed", label: () => speed + "×", name: "Speed", show: () => !!(video && !video.live), run: () => { const all = [1, 1.25, 1.5, 2, 0.5, 0.75]; speed = all[(all.indexOf(speed) + 1) % all.length]; if (ready) player.setPlaybackRate(speed); } },
  { id: "quality", at: 2, icon: () => "quality", label: () => "Quality " + (QUALITY[quality] || ""), name: "Quality", run: menu },
  { id: "pointer", at: 2, icon: () => "pointer", label: () => "", name: "Pointer", run: pointer },
];
for (const b of BUTTONS) {
  const el = (b.el = document.createElement("button"));
  if (b.name) el.setAttribute("aria-label", b.name);
  el.append(document.createElement("i"), document.createElement("span"));
  el.onclick = () => { b.run(); draw(); };
  el.onmousemove = () => go(el);
  $("buttons").children[b.at].append(el);
}
function previous() {
  if (!ready) return;
  if (video.hasPrevious && at() < 5) { report(); post({ type: "previous" }); } else { player.seekTo(0, true); player.playVideo(); }
}

// Below the buttons: rows of videos, or the description in their place. The app sends them when the panel first opens.
let level = 0, asked = null; // level 0 is the buttons, 1 the first row
const line = (n) => [...(n ? $("rows").children[n - 1].querySelectorAll("button") : document.querySelectorAll("#buttons button:not([hidden])"))];
function go(el) {
  const row = el.closest(".row");
  level = row ? [...$("rows").children].indexOf(row) + 1 : 0;
  el.focus({ preventScroll: true });
  $("rows").style.transform = `translateY(calc(${-262 * Math.max(0, level - 1)} * var(--u)))`;
  if (row) el.parentNode.scrollTo({ left: el.offsetLeft - el.parentNode.clientWidth * 0.3, behavior: "smooth" });
}
function step(down, far) {
  hideAt = Date.now() + IDLE;
  if (!document.body.classList.contains("panel")) return void (down && panel(true));
  if (talking()) return stepComment(down, far);
  if (document.body.classList.contains("about")) return void $("about").scrollBy(0, (down ? 1 : -1) * innerHeight * far);
  if (!down && !level) return void panel(false);
  const n = Math.min($("rows").children.length, level + (down ? 1 : -1));
  if (n !== level) n ? go($("rows").children[n - 1].last || line(n)[0]) : focus("play");
}
function about(on) {
  document.body.classList.toggle("about", on);
  $("about").scrollTop = 0;
  if (on) focus("about");
}
function more(m) {
  if (!m) { asked = null; level = 0; about(false); document.body.classList.remove("comments"); threads.video = ""; }
  else { video.liked = m.liked; video.comments = m.comments; }
  $("about").textContent = m ? m.description || "This video has no description." : "";
  $("rows").style.transform = "";
  $("rows").replaceChildren(...((m && m.rows) || []).map((r, row) => {
    const el = document.createElement("div"), h = document.createElement("h2"), list = document.createElement("div");
    el.className = "row"; h.textContent = r.title;
    list.append(...r.items.map((v, index) => {
      const b = document.createElement("button"), img = new Image(), t = document.createElement("span"), len = document.createElement("b");
      b.className = "card"; img.alt = ""; img.loading = "lazy"; img.src = v.image; t.textContent = v.title; len.textContent = v.length; len.hidden = !v.length;
      b.append(img, t, len);
      b.onclick = () => { report(); post({ type: "open", id: video.id, row, index }); };
      b.onfocus = () => { el.last = b; };
      b.onmousemove = () => { if (document.activeElement !== b) { b.focus({ preventScroll: true }); level = row + 1; } };
      return b;
    }));
    el.append(h, list);
    return el;
  }));
}
const by = (notice) => { $("by").textContent = notice || [video && video.by, quiet && "Sound off"].filter(Boolean).join(" · "); };

// Comments, in the place of the whole panel: the best ones first, and the replies to the one that is chosen.
const threads = $("threads"), replies = $("replies");
const talking = () => document.body.classList.contains("comments");
const talk = () => (replies.hidden ? threads : replies);
function comments(on) {
  document.body.classList.toggle("comments", on);
  if (!on) return focus("comments");
  showTalk(threads);
  if (threads.video !== video.id) fill(threads, "");
  threads.last && see(threads.last);
}
function showTalk(list) {
  threads.hidden = list !== threads; replies.hidden = list !== replies;
  $("comments").firstChild.textContent = list === replies ? "Replies" : ["Comments", video.comments].filter(Boolean).join(" · ");
}
function fill(list, parent, ...first) {
  const note = document.createElement("p");
  Object.assign(list, { video: video.id, parent, next: "", last: null, note });
  list.replaceChildren(...first, note);
  list.scrollTop = 0;
  ask(list, "");
}
function ask(list, page) {
  list.asked = page; list.next = "";
  list.note.textContent = "Loading…";
  post({ type: "comments", id: list.video, parent: list.parent, page });
}
function take(c) {
  const list = c.parent ? replies : threads;
  if (list.video !== c.id || list.parent !== c.parent || list.asked !== c.page) return;
  list.asked = null; list.next = c.next || "";
  for (const x of c.items) list.note.before(comment(x, !c.parent));
  list.note.textContent = c.problem || (list.querySelector("button") ? "" : "No comments yet.");
  if (talking() && talk() === list && !list.contains(document.activeElement)) { const b = list.querySelector("button"); if (b) see(b); else if (document.activeElement) document.activeElement.blur(); }
}
function comment(c, top) {
  const make = (tag, text) => Object.assign(document.createElement(tag), { textContent: text || "" });
  const b = make("button"), img = new Image(), text = make("div"), below = make("small"), long = make("p", c.text);
  b.className = "comment"; img.alt = ""; img.loading = "lazy"; if (c.image) img.src = c.image;
  if (c.likes) below.append(make("i", ICON.like), make("span", c.likes));
  if (c.replies) below.append(c.replies + (c.replies === 1 ? " reply" : " replies"));
  text.append(make("b", [c.author, c.ago].filter(Boolean).join(" · ")), long, below);
  b.append(img, text);
  if (top) b.onclick = () => { // the replies, and a long comment in full
    if (!c.replies && long.scrollHeight <= long.clientHeight + 1) return;
    const first = comment({ ...c, replies: 0 }, false);
    first.classList.add("top");
    showTalk(replies);
    if (c.replies) fill(replies, c.id, first); else { Object.assign(replies, { video: video.id, parent: c.id, next: "", last: null, asked: null }); replies.replaceChildren(first); }
    see(first);
  };
  b.onmousemove = () => { if (document.activeElement !== b) b.focus({ preventScroll: true }); };
  return b;
}
function see(b) {
  const list = b.parentNode, top = b.offsetTop, end = top + b.offsetHeight;
  list.last = b;
  b.focus({ preventScroll: true });
  if (top < list.scrollTop) list.scrollTop = top; else if (end > list.scrollTop + list.clientHeight) list.scrollTop = Math.min(top, end - list.clientHeight);
}
function stepComment(down, far) {
  const list = talk(), all = [...list.querySelectorAll("button")], i = all.indexOf(document.activeElement);
  if (i < 0) return void (all[0] && see(all[0]));
  const b = all[i].getBoundingClientRect(), v = list.getBoundingClientRect();
  if (down ? b.bottom > v.bottom + 2 : b.top < v.top - 2) return void list.scrollBy(0, (down ? 1 : -1) * innerHeight * Math.max(far, 0.12)); // longer than the panel
  if (all[i + (down ? 1 : -1)]) see(all[i + (down ? 1 : -1)]);
  if (down && list.next && i > all.length - 6) ask(list, list.next);
}

function like() {
  if (!video.likes) return signAgain();
  video.liked = !video.liked;
  post({ type: "like", id: video.id, on: video.liked });
}
// A sign-in from before the Like button only allows looking.
function signAgain() {
  const was = playing(), back = () => { document.body.classList.remove("message"); dismiss = null; if (was) player.playVideo(); focus("like"); };
  if (was) player.pauseVideo();
  message("Liking needs a new sign-in", "This TV was only allowed to look at your YouTube account. Sign in once more with a code, and it can also like videos for you.", [
    ["Sign in again", () => { dismiss = null; stop(); video = null; panel(false); post({ type: "again" }); }], ["Not now", back]]);
  dismiss = back;
}
const focus = (id) => go(BUTTONS.find((b) => b.id === id).el);
function draw() {
  for (const b of BUTTONS) {
    b.el.hidden = b.show ? !b.show() : false;
    b.el.firstChild.textContent = ICON[b.icon()];
    b.el.lastChild.textContent = b.label();
    b.el.lastChild.hidden = !b.label();
    if (b.on) { b.el.classList.toggle("on", b.on()); b.el.setAttribute("aria-pressed", b.on()); }
  }
  const t = seekTo ?? at(), d = length();
  $("at").textContent = video && video.live ? "Live" : clock(t);
  $("length").textContent = video && video.live ? "" : clock(d);
  $("done").style.width = (d ? Math.min(100, (100 * t) / d) : 0) + "%";
}
function panel(on) {
  const was = document.body.classList.contains("panel");
  document.body.classList.toggle("panel", on);
  hideAt = Date.now() + IDLE;
  if (on && !was) { focus("play"); if (video && asked !== video.id) { asked = video.id; post({ type: "more", id: asked }); } }
  if (!on) document.body.classList.remove("about", "comments");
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

// YouTube's own settings menu, at its list of qualities. own.js moves through it with the remote's keys.
function menu() {
  const frame = $("stage").querySelector("iframe");
  if (!frame || !ready) return;
  panel(false);
  lent = true;
  wake();
  window.postMessage({ tv: "menu" }, location.origin);
}

let dismiss = null; // what Back does in a message, if not leaving the video
function message(title, text, buttons) {
  dismiss = null;
  document.body.classList.add("message");
  const [h, p, row] = $("message").children;
  h.textContent = title; p.textContent = text;
  row.replaceChildren(...buttons.map(([label, run]) => { const b = document.createElement("button"); b.textContent = label; b.onclick = run; b.onmousemove = () => b.focus(); return b; }));
  row.firstChild.focus();
}
const leave = () => { const v = video; quiet = false; stop(); video = null; panel(false); post({ type: "left", id: v && v.id }); };
function failed(code) {
  const v = video, at0 = at(), had = stats, from5 = lastAt, more = v.hasNext ? [["Play the next one", () => post({ type: "next" })]] : [];
  stop();
  clearTimeout(failTimer);
  if (code === "offline") return message("YouTube can't be reached", "Check the TV's internet connection, then try again.", [["Try again", () => play(v)], ["Go back", leave]]);
  if (code === "stalled") {
    const from = at0 || v.start || 0;
    // The data is there and still nothing moves: video waits for its sound, so the sound output is stuck.
    if (had && had.ready >= 3 && had.buffer >= 3 && !quiet) return message("The video is loaded but doesn't start", "The TV's sound output is probably not working. Restarting the TV may help. You can watch without sound until then.", [
      ["Play without sound", () => { quiet = true; play(v, from); }], ["Try again", () => play(v, from)], ["Go back", leave]]);
    return message("The video stopped loading", "The TV gets too little data from YouTube for this quality, or none at all. A lower quality often helps.", [
      ["Try again", () => play(v, from)], ["Choose the quality", () => play(v, from).then(() => { const t = setInterval(() => { if (video !== v || ready) { clearInterval(t); if (video === v) setTimeout(menu, 500); } }, 100); setTimeout(() => clearInterval(t), 20000); })], ...more, ["Go back", leave]]);
  }
  const website = ["Open on YouTube's website", () => { post({ type: "website", id: v.id }); }];
  if (code === 5) return message("YouTube stopped this video", "It stopped again after loading it a second time (error 5). Signing in to the player may help, and so may YouTube's own website.", [["Try again", () => play(v, from5)],
    ["Sign in to the player", () => { video = { ...v, start: from5 }; post({ type: "signin" }); }], website, ...(had && /audio/i.test(had.error) && !quiet ? [["Play without sound", () => { quiet = true; play(v, from5); }]] : []), ...more, ["Go back", leave]]);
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
  const row = said ? [...document.querySelectorAll("#message button")] : talking() ? [...talk().querySelectorAll("button")] : line(level), i = row.indexOf(document.activeElement);
  const once = (f) => { if (!e.repeat) f(); };
  hideAt = Date.now() + IDLE;
  if (key === "left" || key === "right") {
    const way = key === "right" ? 1 : -1;
    if (talking() && !said) return;
    if (said || (shown && seekTo === null)) { const to = row[Math.min(row.length - 1, Math.max(0, i + way))]; if (to) go(to); }
    else skip(10 * way);
  } else if (key === "ok") once(() => { if (i >= 0 && (shown || said)) row[i].click(); else if (!said) toggle(); });
  else if (key === "up" || key === "down") { if (!said) step(key === "down", 0.06); }
  else if (key === "back") once(() => { if (said && dismiss) dismiss(); else if (said || !shown) leave(); else if (talking()) { if (replies.hidden) comments(false); else { showTalk(threads); see(threads.last); } } else if (document.body.classList.contains("about")) about(false); else panel(false); });
  else if (said) return;
  else if (key === "playpause") once(toggle);
  else if (key === "stop") once(leave);
  else if (key === "ff" || key === "rw") skip(key === "ff" ? 30 : -30);
  else if (key === "next") once(() => { if (video && video.hasNext) { report(); post({ type: "next" }); } });
  else if (key === "previous") once(previous);
  else if (key === "menu") once(pointer);
});
addEventListener("mousemove", (e) => { if (e.movementX || e.movementY) { document.body.classList.add("mouse"); hideAt = Date.now() + IDLE; } });
// Scrolling down opens the panel and then goes through its rows; scrolling up goes back the same way.
let wheelAt = 0;
function wheel(down) {
  if (Date.now() - wheelAt < 250) return;
  wheelAt = Date.now();
  step(down, 0.12);
}
addEventListener("wheel", (e) => { if (e.deltaY && video && !document.body.classList.contains("message")) wheel(e.deltaY > 0); }, { passive: true });
// A click in the video gives it the keys; take them back, unless the pointer was asked for.
addEventListener("blur", () => setTimeout(() => { if (!lent && document.activeElement && document.activeElement.localName === "iframe") { document.activeElement.blur(); window.focus(); } }, 50));
addEventListener("message", (e) => {
  if (e.source !== window || !e.data) return;
  if (e.data.tv === "lent") lent = true;
  // The video's frame keeps the mouse to itself; own.js tells when its wheel turns there.
  if (e.data.tv === "wheel" && !lent && video && !document.body.classList.contains("message")) { wheel(e.data.down); }
  // The H.264 choice was made after this video's frame had loaded: load it again.
  if (e.data.tv === "codecs" && video && player) play(video, at() || video.start || 0);
  if (e.data.tv === "moved") { stats = e.data.stats; if (stats.moving) { movedAt = Date.now(); if (++moves > 10) retried = false; } }
  if (e.data.tv === "request" && requests.length < 12) requests.push(`${Math.round(at() || lastAt)} s: ${e.data.what}`);
  if (e.data.tv === "menu-step") post({ type: "menu", step: e.data.menu, buttons: e.data.buttons });
  if (e.data.tv === "nomenu") pointer(); // YouTube changed its menu: the pointer still reaches it
  if (e.data.tv === "returned") { lent = false; if (document.activeElement) document.activeElement.blur(); window.focus(); }
});
// Error 5: the browser could not go on with the video, for example because decoding or the sound output failed. Often that
// passes, so load it again once at the same place.
function broke(v) {
  if (breaking === v) return; // it may say so more than once
  breaking = v;
  const from = at() || lastAt;
  ready = false;
  window.postMessage({ tv: "plain" }, location.origin);
  clearTimeout(failTimer);
  setTimeout(() => { // own.js has told the browser's own reason by then
    if (video !== v) return;
    post({ type: "stalled", code: 5, id: v.id, position: from, quality, retried, stats, requests });
    lastAt = from;
    if (retried) return failed(5);
    retried = true;
    play(v, from, { keep: true });
  }, 2200);
}
function watch() {
  const now = Date.now(), slept = now - tickAt > 3000; // the browser was frozen in the background
  tickAt = now;
  if (slept || !video || !ready || document.body.classList.contains("message") || ![-1, YT.PlayerState.PLAYING, YT.PlayerState.BUFFERING].includes(player.getPlayerState())) { movedAt = now; return; }
  if (now - movedAt < stall) return;
  movedAt = now; moves = 0;
  post({ type: "stalled", id: video.id, position: at(), quality, retried, stats, requests });
  if (retried) return failed("stalled");
  retried = true;
  play(video, at() || video.start || 0, { keep: true });
}
setInterval(() => {
  watch();
  if (playing()) lastAt = at() || lastAt;
  if (document.body.classList.contains("panel")) { draw(); if (playing() && !document.body.classList.contains("about") && !talking() && Date.now() > hideAt) panel(false); }
  if (playing() && Date.now() - reported > 5000) report();
}, 250);

// ---- The app ----

const commands = new EventSource("/commands");
let lost = 0, told = false;
commands.onopen = () => { clearTimeout(lost); lost = 0; };
// A page that was loaded again: after a crash it goes on with the video, after signing in it returns to the app.
const before = sessionStorage.getItem("video"), signing = sessionStorage.getItem("signing"), after = sessionStorage.getItem("after");
sessionStorage.clear();
if (location.hash === "#signed-in") {
  history.replaceState(null, "", "/");
  message("The player is signed in", "Videos now play with this YouTube account. If it has Premium, they play without adverts.", [...(after ? [["Go on with the video", () => play(JSON.parse(after))]] : []), ["Done", leave]]);
} else commands.addEventListener("open", () => setTimeout(() => { if (told) return; if (before && !signing) { const v = JSON.parse(before); captions = v.captions; play(v, v.start, { again: true }); } else leave(); }, signing ? 300 : 3000), { once: true }); // from the connection on: a slow PC needs seconds to get there
addEventListener("pageshow", (e) => { if (e.persisted) location.reload(); });
// Without the app there is nothing to go back to: close.
commands.onerror = () => { lost ||= setTimeout(() => window.postMessage({ tv: "exit" }, location.origin), 6000); };
commands.onmessage = (e) => {
  const c = JSON.parse(e.data);
  told = true;
  if (c.type === "play") { captions = !!c.video.captions; play(c.video); }
  else if (c.type === "more") { if (video && c.id === video.id) more(c); }
  else if (c.type === "comments") { if (video && c.id === video.id) take(c); }
  else if (c.type === "liked") { if (video && c.id === video.id) { video.liked = c.on; draw(); if (c.again) { video.likes = false; signAgain(); } else if (c.problem) { by(c.problem); setTimeout(by, 6000); } } }
  else if (c.type === "stop") { stop(); video = null; }
  else if (c.type === "signin") {
    const next = video && JSON.stringify(video); // signing in because this video stopped
    stop();
    video = null;
    sessionStorage.setItem("signing", "1");
    if (next) sessionStorage.setItem("after", next);
    window.postMessage({ tv: "signin" }, location.origin); // own.js brings us back here afterwards
    setTimeout(() => { location.href = c.url; }, 200);
  }
};
