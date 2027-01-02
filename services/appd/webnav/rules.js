// Per-site adjustments. Only presentation and focus hints belong here: nothing may hide adverts, change what a
// service offers, or misreport the browser.
(function (root) {
  "use strict";

  const DEFAULTS = {
    start: "main a[href], main button, [role=main] a[href]", // preferred first focus
    play: false, // on a page of one title, begin at its play button, whatever the site calls it
    fallback: "", // first focus while there is nothing for `start`
    skip: "", // never focus these
    extra: "", // also focus these
    noHover: "", // moving onto these must not look like a mouse, which would open pop-up cards
    fullscreen: "", // the site's own full-screen button: pressed when a video opens
    lightCodecs: false, // the site offers the same video in several codecs: see codecs.js
  };

  const SITES = {
    "youtube.com": { start: "ytd-watch-flexy video, ytd-video-renderer a#thumbnail, ytd-rich-item-renderer a#thumbnail, ytd-rich-item-renderer a[href^='/watch']", fallback: "ytd-searchbox input, yt-searchbox input, input[name=search_query]", lightCodecs: true, fullscreen: ".ytp-fullscreen-button" },
    "open.spotify.com": { start: "main [data-testid='play-button'], main a[href], main [role=button]" },
    "spa.localhost": { start: ".card", fallback: "#side", noHover: ".side", fullscreen: "#full" }, // tests/e2e.py
    "codecs.localhost": { lightCodecs: true }, // tests/e2e.py
    "netflix.com": { start: ".profile-link, .billboard-links a, .slider-item a", play: true },
    // For these three no element names are known to be right, so: the play button by its words, then any content.
    "primevideo.com": { play: true },
    "disneyplus.com": { play: true },
    "tv.apple.com": { play: true },
    "title.localhost": { play: true }, // tests/e2e.py
    "twitch.tv": { start: ".persistent-player video, [data-a-target='preview-card-image-link']", noHover: "*", fullscreen: "[data-a-target='player-fullscreen-button']" },
  };

  root.TVRules = function (host) {
    const key = Object.keys(SITES).find((s) => host === s || host.endsWith("." + s));
    return Object.assign({}, DEFAULTS, key ? SITES[key] : {});
  };
  root.TVRules.playWords = /^\W*(play|watch now|watch|resume|continue watching|start watching|lecture|regarder|reprendre|ver ahora|reproducir|abspielen|ansehen|riproduci|guarda|assistir)\b(?!.*\b(trailer|preview|bande|teaser)\b)/i;
  root.TVRules.ownPage = "http://player.localhost:47800"; // see own.js
  root.TVRules.lightCodecSites = Object.keys(SITES).filter((s) => SITES[s].lightCodecs);
  if (typeof module !== "undefined") module.exports = root.TVRules;
})(globalThis);
