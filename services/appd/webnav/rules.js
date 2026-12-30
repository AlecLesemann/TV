// Per-site adjustments. Only presentation and focus hints belong here: nothing may hide adverts, change what a
// service offers, or misreport the browser.
(function (root) {
  "use strict";

  const DEFAULTS = {
    start: "main a[href], main button, [role=main] a[href]", // preferred first focus
    fallback: "", // first focus while there is nothing for `start`
    skip: "", // never focus these
    extra: "", // also focus these
    noHover: "", // moving onto these must not look like a mouse, which would open pop-up cards
    fullscreen: "", // the site's own full-screen button: pressed when a video opens
    css: "", // layout for a TV
    lightCodecs: false, // the site offers the same video in several codecs: see codecs.js
  };

  // YouTube from the sofa: three videos in a row, larger text, a clear ring of space, no strip of small icons at the
  // side (the menu button opens the full menu). Everything the site offers, adverts included, stays.
  const YOUTUBE = `
    html { font-size: 12px !important; }
    ytd-rich-grid-renderer { --ytd-rich-grid-items-per-row: 3 !important; --ytd-rich-grid-item-margin: 24px !important; }
    ytd-mini-guide-renderer { display: none !important; }
    ytd-app[mini-guide-visible] ytd-page-manager { margin-left: 0 !important; }
    ytd-rich-item-renderer h3, ytd-rich-item-renderer h3 *, ytd-video-renderer h3, ytd-video-renderer h3 * { font-size: 21px !important; line-height: 28px !important; }
  `;

  const SITES = {
    "youtube.com": { start: "ytd-watch-flexy video, ytd-video-renderer a#thumbnail, ytd-rich-item-renderer a#thumbnail, ytd-rich-item-renderer a[href^='/watch']", fallback: "ytd-searchbox input, yt-searchbox input, input[name=search_query]", css: YOUTUBE, lightCodecs: true, fullscreen: ".ytp-fullscreen-button" },
    "open.spotify.com": { start: "main [data-testid='play-button'], main a[href], main [role=button]" },
    "spa.localhost": { start: ".card", fallback: "#side", noHover: ".side", fullscreen: "#full", css: "#logo { letter-spacing: 3px !important }" }, // tests/e2e.py
    "codecs.localhost": { lightCodecs: true }, // tests/e2e.py
    "netflix.com": { start: ".profile-link, .billboard-links a, .slider-item a" },
    "twitch.tv": { start: ".persistent-player video, [data-a-target='preview-card-image-link']", noHover: "*", fullscreen: "[data-a-target='player-fullscreen-button']" },
  };

  root.TVRules = function (host) {
    const key = Object.keys(SITES).find((s) => host === s || host.endsWith("." + s));
    return Object.assign({}, DEFAULTS, key ? SITES[key] : {});
  };
  root.TVRules.lightCodecSites = Object.keys(SITES).filter((s) => SITES[s].lightCodecs);
  if (typeof module !== "undefined") module.exports = root.TVRules;
})(globalThis);
