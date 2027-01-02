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
  }
  if (globalThis.__tvnav || window !== window.top || location.origin !== TVRules.ownPage) return;
  globalThis.__tvnav = true;
  const send = (msg) => chrome.runtime.sendMessage(msg).catch(() => undefined);
  addEventListener("message", (e) => {
    if (e.source !== window || !e.data) return;
    if (e.data.tv === "exit") send({ type: "exit" });
    if (e.data.tv === "wake") send({ type: "wake" });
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
    else if (msg.type === "wheel" || msg.type === "codecs") window.postMessage({ tv: msg.type, down: msg.down }, location.origin);
    else if (msg.type === "childLeft") window.postMessage({ tv: "returned" }, location.origin);
  });
  const connect = () => { try { chrome.runtime.connect().onDisconnect.addListener(() => setTimeout(connect, 1000)); } catch (_) { /* the extension was updated */ } };
  connect();
  const efficient = async (codec) => (await navigator.mediaCapabilities.decodingInfo({ type: "media-source", video: { contentType: `video/mp4; codecs="${codec}"`, width: 1920, height: 1080, bitrate: 6e6, framerate: 60 } })).powerEfficient;
  Promise.all([efficient("avc1.64002a"), efficient("vp09.00.41.08")]).then(([h264, vp9]) => send({ type: "codecs", h264, vp9, height: innerHeight * devicePixelRatio, own: true }));
})();
