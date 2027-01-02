// SHA-256 and HMAC by hand: browsers hide WebCrypto from pages that come over plain HTTP. Must match src/crypto.rs.
"use strict";
const Crypto = (() => {
  const primes = (n) => { const p = []; for (let i = 2; p.length < n; i++) if (p.every((q) => i % q)) p.push(i); return p; };
  const fraction = (x) => ((x - Math.floor(x)) * 4294967296) | 0;
  const K = primes(64).map((p) => fraction(Math.cbrt(p))), H0 = primes(8).map((p) => fraction(Math.sqrt(p)));
  const rotate = (x, n) => (x >>> n) | (x << (32 - n));

  function sha256(data) {
    const size = (((data.length + 8) >> 6) + 1) << 6, m = new Uint8Array(size), view = new DataView(m.buffer);
    m.set(data);
    m[data.length] = 0x80;
    view.setUint32(size - 4, data.length * 8);
    const h = H0.slice(), w = new Int32Array(64);
    for (let at = 0; at < size; at += 64) {
      for (let i = 0; i < 64; i++) {
        if (i < 16) { w[i] = view.getInt32(at + i * 4); continue; }
        const a = w[i - 15], b = w[i - 2];
        w[i] = w[i - 16] + (rotate(a, 7) ^ rotate(a, 18) ^ (a >>> 3)) + w[i - 7] + (rotate(b, 17) ^ rotate(b, 19) ^ (b >>> 10));
      }
      let [a, b, c, d, e, f, g, x] = h;
      for (let i = 0; i < 64; i++) {
        const t = (x + (rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25)) + ((e & f) ^ (~e & g)) + K[i] + w[i]) | 0;
        const u = ((rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22)) + ((a & b) ^ (a & c) ^ (b & c))) | 0;
        x = g; g = f; f = e; e = (d + t) | 0; d = c; c = b; b = a; a = (t + u) | 0;
      }
      [a, b, c, d, e, f, g, x].forEach((v, i) => { h[i] = (h[i] + v) | 0; });
    }
    const out = new Uint8Array(32), o = new DataView(out.buffer);
    h.forEach((v, i) => o.setInt32(i * 4, v));
    return out;
  }

  const bytes = (s) => new TextEncoder().encode(s);
  const hex = (b) => Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
  const unhex = (s) => Uint8Array.from(s.match(/../g) || [], (x) => parseInt(x, 16));
  const concat = (a, b) => { const r = new Uint8Array(a.length + b.length); r.set(a); r.set(b, a.length); return r; };
  // The key is bytes, at most 64 of them. The parts are joined with |.
  function mac(key, ...parts) {
    const pad = (x) => { const p = new Uint8Array(64).fill(x); key.forEach((k, i) => { p[i] ^= k; }); return p; };
    return sha256(concat(pad(0x5c), sha256(concat(pad(0x36), bytes(parts.join("|"))))));
  }
  function stream(key, number, data) {
    const out = Uint8Array.from(data);
    for (let i = 0; i < out.length; i += 32) mac(key, "block", number, i / 32).forEach((p, j) => { if (i + j < out.length) out[i + j] ^= p; });
    return out;
  }
  const nonce = () => hex(crypto.getRandomValues(new Uint8Array(16)));
  return { sha256, mac, stream, bytes, hex, unhex, nonce };
})();
if (typeof module !== "undefined") module.exports = Crypto;
