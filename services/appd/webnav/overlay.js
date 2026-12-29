// Everything we draw on a page: focus ring, pointer, hint, list picker and the keyboard panel. It sits in a closed
// shadow root inside a popover, so page styles cannot reach it and it stays above full-screen players and dialogs.
(function (root) {
  "use strict";

  const CSS = `
    :host { all: initial; }
    * { box-sizing: border-box; font-family: Inter, "Noto Sans", sans-serif; }
    .ring { position: fixed; border-radius: 10px; pointer-events: none; opacity: 0;
      box-shadow: 0 0 0 4px #fff, 0 0 0 7px rgba(0,0,0,.75), 0 0 28px 8px rgba(120,170,255,.55);
      transition: left .12s ease-out, top .12s ease-out, width .12s ease-out, height .12s ease-out, opacity .12s; }
    .pointer { position: fixed; width: 34px; height: 34px; margin: -17px 0 0 -17px; border-radius: 50%;
      background: rgba(255,255,255,.85); border: 4px solid #10131a; box-shadow: 0 0 0 3px #fff, 0 4px 18px rgba(0,0,0,.6);
      pointer-events: none; display: none; }
    .hint { position: fixed; left: 50%; bottom: 7%; transform: translateX(-50%); padding: 14px 26px; border-radius: 16px;
      background: rgba(16,19,26,.94); color: #fff; font-size: 24px; opacity: 0; transition: opacity .2s; pointer-events: none; }
    .hint.on { opacity: 1; }
    .panel { position: fixed; left: 0; right: 0; bottom: 0; padding: 22px 5vw 30px; background: rgba(16,19,26,.97);
      color: #fff; display: none; box-shadow: 0 -10px 60px rgba(0,0,0,.6); }
    .panel.on { display: block; }
    .field { font-size: 26px; min-height: 40px; margin: 0 auto 14px; max-width: 1100px; white-space: pre; overflow: hidden;
      display: flex; justify-content: flex-end; }
    .field.short { justify-content: flex-start; }
    .field i { font-style: normal; border-left: 3px solid #7aaaff; margin-left: 2px; }
    .row { display: flex; gap: 8px; max-width: 1100px; margin: 0 auto 8px; }
    .key { flex: 1 1 0; min-width: 0; text-align: center; font-size: 24px; line-height: 50px; border-radius: 10px;
      background: #262b36; white-space: nowrap; overflow: hidden; }
    .key.wide { flex-grow: 2; } .key.space { flex-grow: 3; } .key.chip { flex-grow: 1.4; font-size: 20px; } .key.chip.wide { flex-grow: 3; }
    .key.on, .item.on { background: #fff; color: #10131a; }
    .list { max-height: 60vh; overflow: hidden; max-width: 1100px; margin: 0 auto; }
    .item { font-size: 26px; padding: 12px 20px; border-radius: 10px; }
    @media (prefers-reduced-motion: reduce) { * { transition: none !important; } }`;

  let host, shadow, ring, pointer, hint, panel, hintTimer;

  function ensure() {
    if (host && host.isConnected) return true;
    if (!document.documentElement) return false;
    if (!host) {
      host = document.createElement("div");
      host.setAttribute("popover", "manual");
      host.setAttribute("aria-hidden", "true");
      host.style.cssText =
        "all:initial!important;position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;" +
        "margin:0!important;padding:0!important;border:0!important;background:transparent!important;" +
        "pointer-events:none!important;overflow:visible!important;z-index:2147483647!important";
      shadow = host.attachShadow({ mode: "closed" });
      const style = document.createElement("style");
      style.textContent = CSS;
      shadow.append(style);
      const make = (name) => {
        const e = document.createElement("div");
        e.className = name;
        shadow.append(e);
        return e;
      };
      ring = make("ring");
      pointer = make("pointer");
      hint = make("hint");
      panel = make("panel");
    }
    document.documentElement.append(host);
    raise();
    return true;
  }

  // Goes back to the top of the top layer, above whatever became full-screen or modal since.
  function raise() {
    if (!host || !host.isConnected) return;
    try {
      if (host.matches(":popover-open")) host.hidePopover();
      host.showPopover();
    } catch (_) {
      // No popover support in this document: the z-index still covers normal pages.
    }
  }

  function showRing(r) {
    if (!ensure()) return;
    const pad = 4;
    ring.style.left = r.left - pad + "px";
    ring.style.top = r.top - pad + "px";
    ring.style.width = r.right - r.left + pad * 2 + "px";
    ring.style.height = r.bottom - r.top + pad * 2 + "px";
    ring.style.opacity = "1";
  }
  function hideRing() {
    if (ring) ring.style.opacity = "0";
  }
  function showPointer(x, y) {
    if (!ensure()) return;
    pointer.style.display = "block";
    pointer.style.left = x + "px";
    pointer.style.top = y + "px";
  }
  function hidePointer() {
    if (pointer) pointer.style.display = "none";
  }
  function say(text) {
    if (!ensure()) return;
    hint.textContent = text;
    hint.classList.add("on");
    clearTimeout(hintTimer);
    hintTimer = setTimeout(() => hint.classList.remove("on"), 2500);
  }

  // rows: [[{label, wide, space}]], or {items: [text]} for a list.
  function drawPanel(content, at, preview) {
    if (!ensure()) return;
    const nodes = [];
    if (content.items) {
      const list = document.createElement("div");
      list.className = "list";
      content.items.forEach((text, i) => {
        const item = document.createElement("div");
        item.className = "item" + (i === at.col ? " on" : "");
        item.textContent = text;
        list.append(item);
      });
      nodes.push(list);
    } else {
      const field = document.createElement("div");
      field.className = "field" + (preview.length < 40 ? " short" : "");
      const caret = document.createElement("i");
      field.append(preview, caret);
      nodes.push(field);
      content.rows.forEach((keys, r) => {
        const row = document.createElement("div");
        row.className = "row";
        keys.forEach((k, c) => {
          const key = document.createElement("div");
          key.className = "key" + (k.wide ? " wide" : "") + (k.space ? " space" : "") + (k.chip ? " chip" : "") + (r === at.row && c === at.col ? " on" : "");
          key.textContent = k.label;
          row.append(key);
        });
        nodes.push(row);
      });
    }
    panel.replaceChildren(...nodes);
    panel.classList.add("on");
    const on = panel.querySelector(".item.on");
    if (on) on.scrollIntoView({ block: "center" });
  }
  function hidePanel() {
    if (panel) panel.classList.remove("on");
  }

  root.TVOverlay = {
    ensure, raise, showRing, hideRing, showPointer, hidePointer, say, drawPanel, hidePanel,
    owns: (e) => e === host,
    panelHeight: () => (panel ? panel.getBoundingClientRect().height : 0),
  };
})(globalThis);
