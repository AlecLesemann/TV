// Per-site adjustments. Only presentation and focus hints belong here: nothing may hide adverts, change what a
// service offers, or misreport the browser.
(function (root) {
  "use strict";

  const DEFAULTS = {
    start: "main a[href], main button, [role=main] a[href]", // preferred first focus
    skip: "", // never focus these
    extra: "", // also focus these
    lightCodecs: false, // the site offers the same video in several codecs: see codecs.js
  };

  const SITES = {
    "youtube.com": { start: "ytd-rich-item-renderer a#thumbnail, ytd-rich-item-renderer a[href^='/watch']", lightCodecs: true },
    "codecs.localhost": { lightCodecs: true }, // tests/e2e.py
    "netflix.com": { start: ".profile-link, .billboard-links a, .slider-item a" },
    "twitch.tv": { start: "[data-a-target='preview-card-image-link']" },
  };

  root.TVRules = function (host) {
    const key = Object.keys(SITES).find((s) => host === s || host.endsWith("." + s));
    return Object.assign({}, DEFAULTS, key ? SITES[key] : {});
  };
  root.TVRules.lightCodecSites = Object.keys(SITES).filter((s) => SITES[s].lightCodecs);
  if (typeof module !== "undefined") module.exports = root.TVRules;
})(globalThis);
