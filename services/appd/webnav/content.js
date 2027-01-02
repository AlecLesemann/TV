// Remote navigation for one frame. Keys arrive as ordinary key events: arrows, Enter, Escape (Back), Menu and media
// keys. Three modes: focus (move between items), pointer (move a cursor) and player (keys go to the video player).
(function () {
  "use strict";
  if (globalThis.__tvnav) return;
  globalThis.__tvnav = true;

  const O = TVOverlay, G = TVGeometry, K = TVKeyboard;
  const TOP = window === window.top;
  const rules = TVRules(location.hostname);
  const LENT = !TOP && location.ancestorOrigins[0] === TVRules.ownPage; // the video in our own page: see own.js
  const SELECTOR =
    "a[href],button,input:not([type=hidden]),select,textarea,summary,iframe,video[controls],[contenteditable='']," +
    "[contenteditable=true],[role=button],[role=link],[role=menuitem],[role=menuitemradio],[role=menuitemcheckbox]," +
    "[role=tab],[role=option],[role=checkbox],[role=radio],[role=switch],[role=slider],[tabindex]:not([tabindex='-1'])" +
    (rules.extra ? "," + rules.extra : "") + (rules.fullscreen ? ",video" : "");
  const KEYS = {
    ArrowLeft: "left", ArrowRight: "right", ArrowUp: "up", ArrowDown: "down", Enter: "ok", Escape: "back",
    BrowserBack: "back", GoBack: "back", ContextMenu: "menu", MediaPlayPause: "playpause", MediaPlay: "playpause",
    MediaPause: "playpause", MediaStop: "stop", MediaFastForward: "ff", MediaRewind: "rw",
  };

  let current = null; // focused element
  let lastRect = null; // where it was, to recover when the page removes it
  let active = TOP; // this frame has the keys
  let mode = "focus";
  let controlsUntil = 0; // in player mode: until when arrows move between the player's buttons
  let typed = false; // a real keyboard was used in the current field
  let lastBackDialog = null;
  let page = pageKey(); // sites change pages without loading a new document
  let settleUntil = Date.now() + 10000; // until then, or a key, focus may still move to the content once it appears
  let fullscreenUntil = 0; // until when a video that opens may go full screen
  const remembered = new Map(); // page -> what had the focus there
  const cursor = { x: innerWidth / 2, y: innerHeight / 2, held: new Set(), speed: 0, frame: 0 };

  const send = (msg) => chrome.runtime.sendMessage(msg).catch(() => undefined);

  function pageKey() { return location.origin + location.pathname + location.search; }

  // ---- Finding things ----

  function isTextField(e) {
    if (e.isContentEditable || e instanceof HTMLTextAreaElement) return true;
    return e instanceof HTMLInputElement &&
      /^(text|search|email|password|tel|url|number|date|time|month|week|datetime-local)$/.test(e.type) && !e.readOnly;
  }

  function* deepQuery(rootNode, selector) {
    for (const e of rootNode.querySelectorAll("*")) {
      if (e.matches(selector)) yield e;
      const inner = e.shadowRoot || (e.localName.includes("-") && chrome.dom ? chrome.dom.openOrClosedShadowRoot(e) : null);
      if (inner) yield* deepQuery(inner, selector);
    }
  }

  const parentOf = (e) => e.assignedSlot || e.parentElement || (e.getRootNode() instanceof ShadowRoot ? e.getRootNode().host : null);
  function within(e, ancestor) {
    for (; e; e = parentOf(e)) if (e === ancestor) return true;
    return false;
  }

  function scrollerOf(e, axis) {
    for (let p = parentOf(e); p && p !== document.body && p !== document.documentElement; p = parentOf(p)) {
      const size = axis === "x" ? p.scrollWidth - p.clientWidth : p.scrollHeight - p.clientHeight;
      if (size > 4 && /auto|scroll/.test(getComputedStyle(p)[axis === "x" ? "overflowX" : "overflowY"])) return p;
    }
    return null;
  }

  function hitAt(x, y) {
    let e = document.elementFromPoint(x, y);
    while (e) {
      const inner = e.shadowRoot || (e.localName.includes("-") && chrome.dom ? chrome.dom.openOrClosedShadowRoot(e) : null);
      const next = inner && inner.elementFromPoint(x, y);
      if (!next || next === e) break;
      e = next;
    }
    return e;
  }

  function openDialog() {
    let found = null;
    for (const d of document.querySelectorAll("dialog[open],[role=dialog],[role=alertdialog]")) {
      const r = d.getBoundingClientRect();
      if (r.width > 50 && r.height > 50 && d.checkVisibility({ opacityProperty: true, visibilityProperty: true })) found = d;
    }
    return found;
  }

  // Everything that can take focus: [{el, rect}].
  function candidates() {
    const found = [];
    const w = innerWidth, h = innerHeight;
    const scope = document.fullscreenElement && !document.fullscreenElement.matches("video,iframe") ? document.fullscreenElement : document;
    for (const el of deepQuery(scope, SELECTOR)) {
      if (O.owns(el) || el.disabled || el.getAttribute("aria-disabled") === "true" || el.closest("[inert]")) continue;
      if (rules.skip && el.matches(rules.skip)) continue;
      const rect = el.getBoundingClientRect();
      if (rect.width < 8 || rect.height < 8) continue;
      if (rect.bottom < -h || rect.top > 2 * h) continue;
      if (!el.checkVisibility({ opacityProperty: true, visibilityProperty: true })) continue;
      const x = Math.max(rect.left, 0), right = Math.min(rect.right, w);
      const y = Math.max(rect.top, 0), bottom = Math.min(rect.bottom, h);
      if (right - x > 4 && bottom - y > 4) {
        // On screen: something else may cover it. Two points, because badges often sit on one of them.
        const hit = (px, py) => {
          const top = hitAt(px, py);
          return top && (within(top, el) || (within(el, top) && !top.matches("dialog,[role=dialog]")));
        };
        if (!hit((x + right) / 2, (y + bottom) / 2) && !hit(x + (right - x) / 4, y + (bottom - y) / 4)) continue;
      } else if (rect.left >= w || rect.right <= 0) {
        // Beyond the side: reachable only if its own row scrolls there.
        if (!scrollerOf(el, "x")) continue;
      }
      found.push({ el, rect });
    }
    // Of nested items covering the same area keep the outer one, and drop big wrappers around several items.
    return found.filter(({ el, rect }) => {
      const area = rect.width * rect.height;
      for (const o of found) {
        if (o.el === el) continue;
        const other = o.rect.width * o.rect.height;
        if (within(el, o.el) && area > other * 0.7) return false;
        if (within(o.el, el) && area > other * 6 && el.matches("[tabindex]:not(a):not(button):not([role=button]):not([role=link])")) return false;
      }
      return true;
    });
  }

  // The video that fills this frame, if any.
  function player() {
    let best = null, size = 0;
    for (const v of deepQuery(document, "video")) {
      const r = v.getBoundingClientRect();
      const area = Math.max(0, Math.min(r.right, innerWidth) - Math.max(r.left, 0)) * Math.max(0, Math.min(r.bottom, innerHeight) - Math.max(r.top, 0));
      if (area > size && v.readyState > 0) { best = v; size = area; }
    }
    return best && size > innerWidth * innerHeight * 0.7 ? best : null;
  }
  function anyVideo() {
    const all = [...deepQuery(document, "video")].filter((v) => v.readyState > 0);
    return all.find((v) => !v.paused) || player() || all[0] || null;
  }

  // ---- Focus mode ----

  function hover(el) {
    if (rules.noHover && el.matches(rules.noHover)) return;
    const r = el.getBoundingClientRect();
    const init = { bubbles: true, composed: true, clientX: (r.left + r.right) / 2, clientY: (r.top + r.bottom) / 2, view: window };
    el.dispatchEvent(new PointerEvent("pointerover", init));
    el.dispatchEvent(new MouseEvent("mouseover", init));
    el.dispatchEvent(new MouseEvent("mouseenter", { ...init, bubbles: false }));
    el.dispatchEvent(new MouseEvent("mousemove", init));
  }

  function setFocus(el, scroll = true) {
    if (current && current !== el && current.isConnected) {
      current.dispatchEvent(new MouseEvent("mouseout", { bubbles: true, composed: true, relatedTarget: el }));
      current.dispatchEvent(new MouseEvent("mouseleave", { relatedTarget: el }));
    }
    current = el;
    typed = false;
    if (scroll) {
      const r = el.getBoundingClientRect();
      const comfortable = r.top >= innerHeight * 0.08 && r.bottom <= innerHeight * 0.92 && r.left >= 0 && r.right <= innerWidth;
      if (!comfortable) el.scrollIntoView({ block: r.height > innerHeight * 0.8 ? "start" : "center", inline: "center", behavior: "instant" });
    }
    if (el.localName !== "iframe") {
      el.focus({ preventScroll: true });
      hover(el);
    }
    lastRect = plain(el.getBoundingClientRect());
    draw();
  }
  const plain = (r) => ({ left: r.left, top: r.top, right: r.right, bottom: r.bottom });

  function pickFirst() {
    const all = candidates().filter((c) => c.rect.top < innerHeight && c.rect.bottom > 0 && c.rect.left < innerWidth);
    if (!all.length) return false;
    const dialog = openDialog();
    const inDialog = dialog && all.find((c) => within(c.el, dialog));
    const preferred = inDialog || all.find((c) => c.el.matches(rules.start));
    const fallback = rules.fallback && all.find((c) => c.el.matches(rules.fallback));
    const focused = document.activeElement && all.find((c) => c.el === document.activeElement);
    const at = lastRect ? all[G.nearest((lastRect.left + lastRect.right) / 2, (lastRect.top + lastRect.bottom) / 2, all.map((c) => c.rect))] : null;
    setFocus((inDialog || at || focused || preferred || fallback || all[0]).el);
    return true;
  }

  const mark = (el) => el.href || el.id || el.getAttribute("aria-label") || el.textContent.trim().slice(0, 80);

  const saysPlay = (el) => TVRules.playWords.test((el.getAttribute("aria-label") || el.textContent || "").trim().slice(0, 80));

  // While a page is still building up, move from its logo or menu to the content, or to where the user was before.
  function settle() {
    if (Date.now() > settleUntil || openDialog()) return;
    const all = candidates();
    const before = remembered.get(page);
    const find = (selector) => selector && !current?.matches(selector) && all.find((c) => c.el.matches(selector) && c.rect.top < innerHeight);
    // The same link may also be in a menu, which often appears first: wait for the one that was used.
    const same = before ? all.filter((c) => mark(c.el) === before.mark && c.el.matches(rules.start) === before.content) : [];
    const play = rules.play && !before && !(current && current.isConnected && saysPlay(current)) && all.find((c) => saysPlay(c.el) && c.rect.top < innerHeight);
    if (rules.play && !before && !play && current && current.isConnected && saysPlay(current)) return;
    const target = same[G.nearest(before?.x, before?.y, same.map((c) => c.rect))] || play || find(rules.start) || (!current?.matches(rules.start) && find(rules.fallback));
    if (target && target.el !== current) setFocus(target.el);
    if (same.length) settleUntil = 0;
  }

  // The site's own button keeps its controls and shortcuts working. Browser policy allows it without a
  // key press on the sites that have this rule (AutomaticFullscreenAllowedForUrls).
  function goFullscreen() {
    if (document.fullscreenElement) return true;
    const button = rules.fullscreen && [...deepQuery(document, rules.fullscreen)][0];
    if (!button) return false;
    click(button);
    return true;
  }

  const usable = () => current && current.isConnected && current.getBoundingClientRect().width > 0 && current.checkVisibility({ visibilityProperty: true });

  function move(dir) {
    if (!usable()) {
      current = null;
      if (pickFirst()) return;
    }
    const from = current ? plain(current.getBoundingClientRect()) : { left: innerWidth / 2, right: innerWidth / 2, top: 0, bottom: 0 };
    const dialog = openDialog();
    const all = candidates().filter((c) => c.el !== current && (!dialog || within(c.el, dialog)) && !(current && (within(c.el, current) || within(current, c.el))));
    const i = G.best(from, all.map((c) => c.rect), dir);
    const vertical = dir === "up" || dir === "down";
    if (i >= 0) {
      const target = all[i];
      if (target.el.localName === "iframe") return enterFrame(target.el, dir);
      return setFocus(target.el);
    }
    if (vertical || scrollerOf(current || document.body, "x")) {
      const scroller = (current && scrollerOf(current, vertical ? "y" : "x")) || document.scrollingElement || document.body;
      const key = vertical ? "scrollTop" : "scrollLeft";
      const before = scroller[key];
      const step = (dir === "up" || dir === "left" ? -1 : 1) * (vertical ? innerHeight : innerWidth) * 0.6;
      scroller.scrollBy({ [vertical ? "top" : "left"]: step, behavior: "instant" });
      if (scroller[key] !== before) {
        draw();
        return;
      }
    }
    if (!TOP) send({ type: "leave", dir });
  }

  function enterFrame(frame, dir) {
    current = frame;
    lastRect = plain(frame.getBoundingClientRect());
    O.hideRing();
    active = false;
    frame.focus({ preventScroll: true });
    frame.scrollIntoView({ block: "nearest", behavior: "instant" });
    if (frame.contentWindow) frame.contentWindow.focus();
    send({ type: "enter", dir, mode });
  }

  function click(el, x, y) {
    const r = el.getBoundingClientRect();
    const init = {
      bubbles: true, cancelable: true, composed: true, view: window, button: 0, detail: 1,
      clientX: x ?? (r.left + r.right) / 2, clientY: y ?? (r.top + r.bottom) / 2,
    };
    const pointerInit = { ...init, pointerId: 1, pointerType: "mouse", isPrimary: true };
    el.dispatchEvent(new PointerEvent("pointerdown", { ...pointerInit, buttons: 1 }));
    el.dispatchEvent(new MouseEvent("mousedown", { ...init, buttons: 1 }));
    el.dispatchEvent(new PointerEvent("pointerup", pointerInit));
    el.dispatchEvent(new MouseEvent("mouseup", init));
    if (typeof el.click === "function") el.click();
    else el.dispatchEvent(new MouseEvent("click", init)); // SVG elements have no click()
  }

  function activate(el, x, y) {
    if (isTextField(el)) return K.open(el);
    if (el.localName === "select") return K.openSelect(el);
    if (el.localName === "video") return void (goFullscreen() || togglePlay(el));
    const r = el.getBoundingClientRect();
    remembered.set(page, { mark: mark(el), content: el.matches(rules.start), x: (r.left + r.right) / 2, y: (r.top + r.bottom) / 2 });
    if (remembered.size > 50) remembered.delete(remembered.keys().next().value);
    if (rules.fullscreen) fullscreenUntil = Date.now() + 15000;
    click(el, x, y);
  }

  // ---- Pointer mode ----

  function setMode(next) {
    mode = next;
    if (mode === "pointer") {
      O.hideRing();
      if (usable()) {
        const r = current.getBoundingClientRect();
        cursor.x = Math.min(innerWidth - 5, Math.max(5, (r.left + r.right) / 2));
        cursor.y = Math.min(innerHeight - 5, Math.max(5, (r.top + r.bottom) / 2));
      }
      O.showPointer(cursor.x, cursor.y);
    } else {
      cursor.held.clear();
      O.hidePointer();
      const all = candidates();
      const i = G.nearest(cursor.x, cursor.y, all.map((c) => c.rect));
      if (i >= 0 && all[i].el.localName !== "iframe") setFocus(all[i].el, false);
    }
  }

  function steer(time) {
    if (!cursor.held.size || mode !== "pointer") {
      cursor.frame = 0;
      return;
    }
    const dt = Math.min(0.05, cursor.last ? (time - cursor.last) / 1000 : 0.016);
    cursor.last = time;
    cursor.speed = Math.min(1500, cursor.speed + 1800 * dt);
    let dx = 0, dy = 0;
    if (cursor.held.has("left")) dx -= cursor.speed * dt;
    if (cursor.held.has("right")) dx += cursor.speed * dt;
    if (cursor.held.has("up")) dy -= cursor.speed * dt;
    if (cursor.held.has("down")) dy += cursor.speed * dt;
    pointTo(cursor.x + dx, cursor.y + dy, dx, dy);
    cursor.frame = requestAnimationFrame(steer);
  }
  function pointTo(x, y, dx, dy) {
    if (y < 10 || y > innerHeight - 10) {
      const under = hitAt(cursor.x, cursor.y);
      ((under && scrollerOf(under, "y")) || document.scrollingElement || document.body).scrollBy({ top: dy, behavior: "instant" });
    }
    cursor.x = Math.min(innerWidth - 5, Math.max(5, x));
    cursor.y = Math.min(innerHeight - 5, Math.max(5, y));
    O.showPointer(cursor.x, cursor.y);
    const under = hitAt(cursor.x, cursor.y);
    if (under) {
      under.dispatchEvent(new MouseEvent("mousemove", { bubbles: true, composed: true, clientX: cursor.x, clientY: cursor.y, view: window }));
      if (under !== cursor.over) {
        if (cursor.over) cursor.over.dispatchEvent(new MouseEvent("mouseout", { bubbles: true, composed: true, relatedTarget: under }));
        under.dispatchEvent(new MouseEvent("mouseover", { bubbles: true, composed: true, clientX: cursor.x, clientY: cursor.y }));
        cursor.over = under;
      }
    }
  }
  function pressPointer() {
    const el = hitAt(cursor.x, cursor.y);
    if (!el) return;
    if (el.localName === "iframe") {
      const r = el.getBoundingClientRect();
      O.hidePointer();
      active = false;
      current = el;
      el.focus({ preventScroll: true });
      if (el.contentWindow) el.contentWindow.focus();
      send({ type: "enter", mode: "pointer", x: cursor.x - r.left, y: cursor.y - r.top, click: true });
      return;
    }
    const field = el.closest("input,textarea,select,[contenteditable=true],[contenteditable='']");
    const label = el.closest("label");
    if (field) activate(field, cursor.x, cursor.y);
    else if (label && label.control && isTextField(label.control)) K.open(label.control);
    else click(el, cursor.x, cursor.y);
  }

  // ---- Player ----

  function togglePlay(v) {
    if (v.paused) v.play().catch(() => {});
    else v.pause();
  }
  function wakeControls(v) {
    const r = v.getBoundingClientRect();
    const at = { bubbles: true, composed: true, clientX: (r.left + r.right) / 2, clientY: (r.top + r.bottom) / 2, view: window };
    const el = hitAt(at.clientX, at.clientY) || v;
    for (const dx of [0, 3]) {
      el.dispatchEvent(new PointerEvent("pointermove", { ...at, clientX: at.clientX + dx, pointerType: "mouse" }));
      el.dispatchEvent(new MouseEvent("mousemove", { ...at, clientX: at.clientX + dx }));
    }
  }
  // Skipping is left to the site's own shortcuts: setting currentTime directly breaks some protected players.
  function skip(v, dir) {
    const name = dir === "ff" ? "ArrowRight" : "ArrowLeft";
    const target = document.activeElement && document.activeElement !== document.body ? document.activeElement : v;
    const code = dir === "ff" ? 39 : 37;
    const before = v.currentTime;
    target.dispatchEvent(new KeyboardEvent("keydown", { key: name, code: name, keyCode: code, which: code, bubbles: true, composed: true, cancelable: true }));
    target.dispatchEvent(new KeyboardEvent("keyup", { key: name, code: name, keyCode: code, which: code, bubbles: true, composed: true }));
    // A plain, unprotected video with no shortcuts of its own can be moved directly.
    if (!v.mediaKeys) setTimeout(() => {
      if (Math.abs(v.currentTime - before) < 2 && Number.isFinite(v.duration)) {
        v.currentTime = Math.max(0, Math.min(v.duration - 1, before + (dir === "ff" ? 10 : -10)));
      }
    }, 150);
  }

  // Returns "pass" to let the page have the key, "used" when handled, or null to continue with focus mode.
  function playerKey(name) {
    const v = player();
    if (!v || mode === "pointer") return null;
    if (Date.now() < controlsUntil) {
      if (name === "back") {
        controlsUntil = 0;
        O.hideRing();
        return "used";
      }
      controlsUntil = Date.now() + 5000;
      wakeControls(v);
      return null;
    }
    if (name === "ok") {
      togglePlay(v);
      wakeControls(v);
      return "used";
    }
    if (name === "left" || name === "right") {
      skip(v, name === "right" ? "ff" : "rw");
      wakeControls(v);
      return "used";
    }
    if (name === "up" || name === "down") {
      controlsUntil = Date.now() + 5000;
      wakeControls(v);
      setTimeout(() => {
        const all = candidates().filter((c) => c.el.localName !== "video" && c.rect.width < innerWidth * 0.9);
        const i = G.nearest(innerWidth / 2, name === "down" ? innerHeight : 0, all.map((c) => c.rect));
        if (i >= 0) setFocus(all[i].el, false);
      }, 200);
      return "used";
    }
    return null;
  }

  // ---- Back ----

  function back() {
    if (mode === "pointer") return setMode("focus");
    const dialog = openDialog();
    if (dialog && dialog !== lastBackDialog) {
      // Offer Escape to the page first; if the dialog ignores it, press its close button.
      lastBackDialog = dialog;
      const init = { key: "Escape", code: "Escape", keyCode: 27, which: 27, bubbles: true, composed: true, cancelable: true };
      (within(document.activeElement, dialog) ? document.activeElement : dialog).dispatchEvent(new KeyboardEvent("keydown", init));
      setTimeout(() => {
        if (openDialog() !== dialog) return void (lastBackDialog = null);
        if (dialog.matches("dialog:modal")) dialog.close();
        else {
          const shut = [...dialog.querySelectorAll("button,[role=button]")].find((b) => /close|dismiss|cancel|not now|no thanks|fermer/i.test(b.getAttribute("aria-label") || b.textContent));
          if (shut) click(shut);
        }
      }, 120);
      return;
    }
    lastBackDialog = null;
    send({ type: "back" });
  }

  // ---- Keys ----

  function onKeyDown(e) {
    if (!e.isTrusted) return;
    if (!TOP && !active) activateFrame();
    active = true;
    const name = KEYS[e.key] || (e.key === "Unidentified" ? KEYS[e.code] : undefined);
    if (!name) {
      const field = document.activeElement;
      if (e.key.length === 1 && field && isTextField(field)) {
        typed = true;
        requestAnimationFrame(K.refresh);
      }
      return;
    }
    settleUntil = 0;
    fullscreenUntil = 0;
    if (e.ctrlKey || e.altKey || e.metaKey) return;
    const take = () => {
      e.preventDefault();
      e.stopImmediatePropagation();
    };

    if (K.isOpen()) {
      if (name === "ok" && typed) K.close(); // Enter on a real keyboard: let the page have it
      else {
        take();
        if (!(name === "ok" && e.repeat)) K.key(name);
        draw();
        return;
      }
    }
    if (name === "menu" || (LENT && name === "back")) {
      take();
      if (e.repeat) return;
      if (LENT) return void send({ type: "back" });
      setMode(mode === "pointer" ? "focus" : "pointer");
      O.say(mode === "pointer" ? "Pointer on. Press Menu to turn it off." : "Pointer off");
      return;
    }
    if (name === "playpause" || name === "stop" || name === "ff" || name === "rw") {
      const v = anyVideo();
      if (!v) return; // let the browser's own media handling try
      take();
      if (name === "playpause") {
        if (!e.repeat) togglePlay(v);
      } else if (name === "stop") v.pause();
      else skip(v, name);
      wakeControls(v);
      return;
    }

    const used = playerKey(name);
    if (used === "pass") return;
    if (used === "used") return take();

    if (name === "back") {
      take();
      if (!e.repeat) back();
      return;
    }
    if (mode === "pointer") {
      take();
      if (name === "ok") {
        if (!e.repeat) pressPointer();
        return;
      }
      if (!cursor.held.size) {
        cursor.speed = 250;
        cursor.last = 0;
      }
      cursor.held.add(name);
      if (!cursor.frame) cursor.frame = requestAnimationFrame(steer);
      return;
    }

    const field = document.activeElement;
    if (typed && field && isTextField(field) && name !== "up" && name !== "down") return; // editing with a keyboard
    if (field && field === current && (field.type === "range" || field.getAttribute("role") === "slider") && (name === "left" || name === "right")) return;
    take();
    if (name === "ok") {
      if (e.repeat) return;
      if (!usable()) return void pickFirst();
      if (current.localName === "iframe") return enterFrame(current);
      activate(current);
    } else move(name);
  }

  function onKeyUp(e) {
    const name = KEYS[e.key];
    if (!e.isTrusted || !name) return;
    if (cursor.held.delete(name) && !cursor.held.size) cursor.speed = 0;
    if (mode === "pointer" || K.isOpen()) e.stopImmediatePropagation();
  }

  // ---- Keeping the ring in place ----

  function draw() {
    const show = active && mode === "focus" && usable() && (!player() || Date.now() < controlsUntil);
    if (!show) return O.hideRing();
    const r = current.getBoundingClientRect();
    if (r.bottom < 0 || r.top > innerHeight) return O.hideRing();
    lastRect = plain(r);
    O.showRing({
      left: Math.max(6, r.left), top: Math.max(6, r.top), right: Math.min(innerWidth - 6, r.right), bottom: Math.min(innerHeight - 6, r.bottom),
    });
  }

  function activateFrame() {
    active = true;
    chrome.runtime.sendMessage({ type: "claim" }).then((pending) => {
      if (LENT && (!pending || pending.mode !== "pointer")) active = false; // a mouse click: our page takes the keys back
      if (!pending || !active) return;
      if (pending.mode === "pointer") {
        mode = "pointer";
        if (pending.x !== undefined) {
          cursor.x = pending.x;
          cursor.y = pending.y;
        }
        O.showPointer(cursor.x, cursor.y);
        if (pending.click) pressPointer();
        return;
      }
      if (pending.dir) {
        // Start at the side we came in from.
        const all = candidates();
        const y = pending.dir === "up" ? innerHeight : pending.dir === "down" ? 0 : innerHeight / 2;
        const x = pending.dir === "left" ? innerWidth : pending.dir === "right" ? 0 : innerWidth / 2;
        const i = G.nearest(x, y, all.map((c) => c.rect));
        if (i >= 0) return setFocus(all[i].el);
      }
      if (!usable()) pickFirst();
    }, () => {});
  }

  function tick() {
    if (document.hidden) return;
    if (page !== pageKey()) {
      page = pageKey();
      settleUntil = Date.now() + 10000;
      lastRect = null;
    }
    if (active && mode === "focus" && !K.isOpen() && !player()) settle();
    if (Date.now() < fullscreenUntil) {
      const v = anyVideo();
      if (v && !v.paused && v.getBoundingClientRect().width > innerWidth * 0.4 && goFullscreen()) fullscreenUntil = 0;
    }
    if (active && mode === "focus" && !K.isOpen()) {
      if (!usable() && !player()) {
        current = null;
        pickFirst();
      } else {
        const dialog = openDialog();
        if (dialog && current && !within(current, dialog)) pickFirst();
      }
    }
    draw();
  }

  addEventListener("keydown", onKeyDown, true);
  addEventListener("keyup", onKeyUp, true);
  addEventListener("contextmenu", (e) => { if (e.button !== 2) e.preventDefault(); }, true);
  addEventListener("scroll", draw, { capture: true, passive: true });
  addEventListener("resize", draw);
  document.addEventListener("fullscreenchange", () => { O.raise(); draw(); });
  document.addEventListener("toggle", (e) => { if (!O.owns(e.target) && e.newState === "open") O.raise(); }, true);
  addEventListener("focus", (e) => { if (e.target === window && !TOP) activateFrame(); }, true);
  // Mouse hover moves the focus instead of adding a second highlight.
  addEventListener("mousemove", (e) => {
    if (!e.isTrusted || (!e.movementX && !e.movementY) || K.isOpen()) return;
    const el = e.target.closest && e.target.closest(SELECTOR);
    if (el && el !== current && el.localName !== "iframe" && !player()) {
      current = el;
      draw();
    }
  }, { capture: true, passive: true });
  document.addEventListener("focusin", (e) => {
    const el = e.composedPath()[0];
    if (el !== current && el.matches && el.matches(SELECTOR) && el.localName !== "iframe" && !K.isOpen()) {
      const r = el.getBoundingClientRect();
      if (r.width >= 8 && r.height >= 8) {
        current = el;
        draw();
      }
    }
  }, true);

  chrome.runtime.onMessage.addListener((msg, _sender, reply) => {
    if (msg.type === "ping") reply("ok");
    else if (msg.type === "childLeft" && document.activeElement && document.activeElement.localName === "iframe") {
      const frame = document.activeElement;
      frame.blur();
      window.focus();
      active = true;
      current = frame;
      move(msg.dir);
      if (current === frame) enterFrame(frame, msg.dir); // nothing further that way
    } else if (msg.type === "wake" && LENT) {
      const v = anyVideo();
      if (v) wakeControls(v); // the player's own bar, for a moment
    } else if (msg.type === "inactive") {
      active = false;
      if (mode === "pointer") {
        mode = "focus";
        cursor.held.clear();
        O.hidePointer();
      }
      O.hideRing();
    }
  });

  // See "Recovery of pages" in background.js.
  function connect() {
    try {
      chrome.runtime.connect().onDisconnect.addListener(() => setTimeout(connect, 1000));
    } catch (_) {
      // The extension was updated; the next page load gets the new one.
    }
  }
  if (TOP) connect();

  // Tell the background worker which codecs this PC decodes in hardware.
  async function reportCodecs() {
    const efficient = async (codec) => {
      const video = { contentType: `video/mp4; codecs="${codec}"`, width: 1920, height: 1080, bitrate: 6e6, framerate: 60 };
      return (await navigator.mediaCapabilities.decodingInfo({ type: "media-source", video })).powerEfficient;
    };
    const [h264, vp9] = await Promise.all([efficient("avc1.64002a"), efficient("vp09.00.41.08")]);
    send({ type: "codecs", h264, vp9, height: innerHeight * devicePixelRatio });
  }
  if (TOP && rules.lightCodecs) reportCodecs().catch(() => {});

  const start = () => {
    O.ensure();
    draw();
    setInterval(tick, 400);
  };
  if (document.readyState === "loading") addEventListener("DOMContentLoaded", start);
  else start();
})();
