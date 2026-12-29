// On-screen keyboard and list picker, driven by the D-pad. Text goes in through execCommand, which produces the same
// input events as typing, so sites built on React and similar frameworks notice it.
(function (root) {
  "use strict";
  const O = root.TVOverlay;

  const LETTERS = ["1234567890", "qwertyuiop", "asdfghjkl'", "zxcvbnm,.-"];
  const SYMBOLS = ["1234567890", "!@#$%^&*()", "-_=+[]{}\\|", ";:\"'<>,.?/~`"];
  const CHIPS = ["@", ".com", ".ca", "@gmail.com"];

  let field = null;
  let list = null;
  let at = { row: 1, col: 0 };
  let shift = false;
  let symbols = false;

  function rows() {
    const keys = (symbols ? SYMBOLS : LETTERS).map((r) =>
      [...r].map((c) => ({ label: shift && !symbols ? c.toUpperCase() : c, text: true }))
    );
    keys.push([
      { label: "Shift", act: "shift", wide: true },
      { label: symbols ? "abc" : "#+=", act: "symbols", wide: true },
      ...(field && /^(text|email|url|)$/.test(field.type || "") ? CHIPS.map((c) => ({ label: c, text: true, chip: true, wide: c.length > 4 })) : []),
      { label: "Space", insert: " ", space: true },
      { label: "Delete", act: "delete", wide: true },
      { label: "Clear", act: "clear", wide: true },
      { label: "Done", act: "done", wide: true },
    ]);
    return keys;
  }

  function preview() {
    const v = field.isContentEditable ? field.textContent : field.value;
    return field.type === "password" ? "\u2022".repeat(v.length) : v;
  }

  function draw() {
    if (list) O.drawPanel({ items: list.items }, at, "");
    else if (field) O.drawPanel({ rows: rows() }, at, preview());
  }

  function insert(text) {
    field.focus({ preventScroll: true });
    if (!document.execCommand("insertText", false, text) && "value" in field) {
      // Fallback for fields execCommand refuses, going round frameworks that shadow the value property.
      const proto = field instanceof HTMLTextAreaElement ? HTMLTextAreaElement : HTMLInputElement;
      Object.getOwnPropertyDescriptor(proto.prototype, "value").set.call(field, field.value + text);
      field.dispatchEvent(new InputEvent("input", { bubbles: true, data: text, inputType: "insertText" }));
    }
  }

  function press(key) {
    if (key.text) {
      insert(key.label);
      if (shift && !symbols) shift = false;
    } else if (key.insert) insert(key.insert);
    else if (key.act === "shift") shift = !shift;
    else if (key.act === "symbols") symbols = !symbols;
    else if (key.act === "delete") {
      field.focus({ preventScroll: true });
      document.execCommand("delete");
    } else if (key.act === "clear") {
      field.focus({ preventScroll: true });
      if (field.select) field.select();
      else document.execCommand("selectAll");
      document.execCommand("delete");
    } else if (key.act === "done") return submit();
    draw();
  }

  // Done behaves like Enter: the page sees the key, and a form with nothing left to fill in is submitted.
  function submit() {
    const f = field;
    close();
    const init = { key: "Enter", code: "Enter", keyCode: 13, which: 13, bubbles: true, cancelable: true };
    const proceed = f.dispatchEvent(new KeyboardEvent("keydown", init));
    f.dispatchEvent(new KeyboardEvent("keyup", init));
    if (!proceed || !f.form) return;
    const empty = [...f.form.elements].some(
      (e) => e !== f && e.matches("input:not([type=hidden]):not([type=checkbox]):not([type=radio]):not([type=submit]):not([type=button])") &&
        !e.value && e.checkVisibility()
    );
    if (!empty) f.form.requestSubmit();
  }

  function moveKeys(dir) {
    const r = rows();
    if (dir === "left") at.col = (at.col - 1 + r[at.row].length) % r[at.row].length;
    else if (dir === "right") at.col = (at.col + 1) % r[at.row].length;
    else {
      const next = at.row + (dir === "down" ? 1 : -1);
      if (next < 0 || next >= r.length) return;
      // Keep the horizontal position between rows whose keys have different widths.
      const weight = (k) => (k.space ? 3 : k.chip ? (k.wide ? 3 : 1.4) : k.wide ? 2 : 1);
      const total = r[at.row].reduce((s, k) => s + weight(k), 0);
      const x = (r[at.row].slice(0, at.col).reduce((s, k) => s + weight(k), 0) + weight(r[at.row][at.col]) / 2) / total;
      const nextTotal = r[next].reduce((s, k) => s + weight(k), 0);
      let sum = 0;
      at.row = next;
      at.col = r[next].findIndex((k) => (sum += weight(k)) / nextTotal > x);
      if (at.col < 0) at.col = r[next].length - 1;
    }
  }

  function open(target) {
    field = target;
    list = null;
    at = { row: 1, col: 0 };
    shift = false;
    symbols = target.type === "number" || target.type === "tel";
    if (symbols) at.row = 0;
    target.focus({ preventScroll: true });
    if (target.setSelectionRange && /^(text|search|url|tel|password)$/.test(target.type)) {
      target.setSelectionRange(target.value.length, target.value.length);
    }
    draw();
    // Keep the field visible above the panel.
    const bottom = target.getBoundingClientRect().bottom;
    const limit = innerHeight - O.panelHeight() - 20;
    if (bottom > limit) (document.scrollingElement || document.body).scrollBy(0, bottom - limit);
  }

  function openSelect(select) {
    const options = [...select.options].filter((o) => !o.disabled);
    if (!options.length) return;
    list = { items: options.map((o) => o.label), options, select };
    at = { row: 0, col: Math.max(0, options.indexOf(select.selectedOptions[0])) };
    draw();
  }

  function close() {
    field = null;
    list = null;
    O.hidePanel();
  }

  // Returns true when the key was used.
  function key(name) {
    if (list) {
      if (name === "up") at.col = Math.max(0, at.col - 1);
      else if (name === "down") at.col = Math.min(list.items.length - 1, at.col + 1);
      else if (name === "back") return close(), true;
      else if (name === "ok") {
        const { select, options } = list;
        const value = options[at.col].value;
        close();
        if (select.value !== value) {
          select.value = value;
          select.dispatchEvent(new Event("input", { bubbles: true }));
          select.dispatchEvent(new Event("change", { bubbles: true }));
        }
        return true;
      }
      draw();
      return true;
    }
    if (!field) return false;
    if (!field.isConnected) return close(), false;
    if (name === "back") close();
    else if (name === "ok") press(rows()[at.row][at.col]);
    else if (name === "playpause") press({ act: "delete" });
    else if (["left", "right", "up", "down"].includes(name)) {
      moveKeys(name);
      draw();
    }
    return true;
  }

  root.TVKeyboard = {
    open, openSelect, close, key,
    isOpen: () => !!(field || list),
    field: () => field,
    refresh: () => field && draw(),
  };
})(globalThis);
