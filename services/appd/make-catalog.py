#!/usr/bin/env python3
"""Writes apps/catalog/: manifests and artwork. Run by hand after editing, then commit the result.

usage: make-catalog.py FONT.otf SIMPLE_ICONS_DIR   (needs fonttools; Inter Bold; the simple-icons npm package)

Artwork here is plain lettering, except the logos whose owners allow showing them for an app that opens or works with
their service (GLYPHS). For the others the TV downloads the logo from the service itself: see logos.json.
"""
import json, pathlib, re, sys
from fontTools.misc.transform import Transform
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont

ROOT = pathlib.Path(__file__).resolve().parents[2] / "apps/catalog"
font = TTFont(sys.argv[1])
icons = pathlib.Path(sys.argv[2]) / "icons"
glyphs, cmap, advance = font.getGlyphSet(), font.getBestCmap(), font["hmtx"]

GLYPHS = {"plex-htpc": ("plex", "#ebaf00"), "jellyfin": ("jellyfin", "#00a4dc"), "spotify-web": ("spotify", "#1ed760")}


def lettering(text, x, y, w, h, fill):
    """Text as an outline, centred in a box and scaled to fit it."""
    def draw(pen, t):
        at = 0
        for ch in text:
            name = cmap[ord(ch)]
            glyphs[name].draw(TransformPen(pen, t.translate(at, 0)))
            at += advance[name][0]
    bounds = BoundsPen(glyphs)
    draw(bounds, Transform())
    x0, y0, x1, y1 = bounds.bounds
    s = min(w / (x1 - x0), h / (y1 - y0))
    pen = SVGPathPen(glyphs, ntos=lambda v: f"{v:.1f}".rstrip("0").rstrip("."))
    draw(pen, Transform(s, 0, 0, -s, x + w / 2 - s * (x0 + x1) / 2, y + h / 2 + s * (y0 + y1) / 2))
    return f'<path fill="{fill}" d="{pen.getCommands()}"/>'


def art(app, width, height):
    top, bottom, ink = app["colors"]
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width}" height="{height}">',
           f'<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{top}"/><stop offset="1" stop-color="{bottom}"/></linearGradient></defs>',
           f'<rect width="{width}" height="{height}" fill="url(#g)"/>']
    if app["id"] in GLYPHS:
        slug, colour = GLYPHS[app["id"]]
        path = re.search(r'<path d="([^"]+)"', (icons / f"{slug}.svg").read_text())[1]
        size = height * 0.5
        out.append(f'<path fill="{colour}" transform="translate({(width - size) / 2:g} {(height - size) / 2:g}) scale({size / 24:g})" d="{path}"/>')
    else:
        box = 0.62 if width > height else 0.74
        out.append(lettering(app["name"], width * (1 - box) / 2, height * 0.34, width * box, height * 0.32, ink))
    return "\n".join(out) + "\n</svg>\n"


UNTESTED = "Not yet tested with a subscription on this TV."
web = {"kind": "web", "category": "video", "keymap": "web", "preinstalled": True}
APPS = [
    dict(web, id="youtube-web", name="YouTube website", preinstalled=False, url="https://www.youtube.com/", description="The YouTube website in a browser, for videos that only play there.",
         limitations=["Works without signing in. Sign in for subscriptions and history.", "Purchased films may play in lower quality in a browser."], colors=("#c4161c", "#5c0508", "#ffffff")),
    dict(web, id="netflix", name="Netflix", url="https://www.netflix.com/", description="Series, films, documentaries and live events.",
         drm="widevine", subscription=True, limitations=["Requires a Netflix subscription.", "Up to 1080p. Netflix does not officially support Linux.", UNTESTED],
         search_url="https://www.netflix.com/search?q={query}", colors=("#2a0a0d", "#0a0203", "#e50914")),
    dict(web, id="primevideo", name="Prime Video", url="https://www.primevideo.com/", description="Amazon Originals, films, series and channels.",
         drm="widevine", subscription=True, limitations=["Requires an Amazon Prime or Prime Video subscription.", "Standard definition on this device: Amazon limits quality on Linux.", UNTESTED],
         search_url="https://www.primevideo.com/search?phrase={query}", colors=("#1a98ff", "#0b3f82", "#ffffff")),
    dict(web, id="disneyplus", name="Disney+", url="https://www.disneyplus.com/", description="Disney, Pixar, Marvel, Star Wars and National Geographic.",
         drm="widevine", subscription=True, limitations=["Requires a Disney+ subscription.", "Low resolution on this device, about 480p according to viewers.", UNTESTED],
         colors=("#123a8c", "#050f33", "#ffffff")),
    dict(web, id="appletv", name="Apple TV", url="https://tv.apple.com/", description="Apple TV+ originals, films and live sport.",
         drm="widevine", subscription=True, limitations=["Requires an Apple TV+ subscription.", "Apple does not say whether playback works on Linux.", UNTESTED],
         search_url="https://tv.apple.com/search?term={query}", colors=("#3a3d45", "#08090b", "#ffffff")),
    dict(web, id="crave", name="Crave", url="https://www.crave.ca/", description="HBO, Showtime and Canadian series and films.",
         drm="widevine", subscription=True, preinstalled=False, limitations=["Requires a Crave subscription.", "Videos probably do not play: Crave says its protected video usually does not work on Linux."],
         colors=("#0a7fb8", "#04304a", "#ffffff")),
    dict(web, id="paramountplus", name="Paramount+", url="https://www.paramountplus.com/", description="Paramount films, CBS series and live sport.",
         drm="widevine", subscription=True, limitations=["Requires a Paramount+ subscription.", "Paramount+ lists only Windows and Mac computers as supported.", UNTESTED],
         colors=("#0064ff", "#00246b", "#ffffff")),
    dict(web, id="twitch", name="Twitch", url="https://www.twitch.tv/", description="Live streams of games, music and conversation.",
         limitations=["Works without signing in. Sign in to chat and follow channels."],
         search_url="https://www.twitch.tv/search?term={query}", colors=("#9146ff", "#3b1480", "#ffffff")),
    dict(web, id="spotify-web", name="Spotify website", category="music", preinstalled=False, url="https://open.spotify.com/", description="The Spotify website in a browser, for accounts without Premium.",
         drm="widevine", limitations=["Requires a Spotify account. Premium removes adverts.", "Uses the Spotify web player.", "Not yet tested with an account on this TV."],
         search_url="https://open.spotify.com/search/{query}", colors=("#1c1c1c", "#000000", "#ffffff")),
    dict(id="plex-htpc", name="Plex HTPC", kind="flatpak", ref="tv.plex.PlexHTPC", category="video", description="Plex's own app for computers, as an alternative to the one on this TV.",
         limitations=["Requires a Plex account and a Plex Media Server.", "HDR video is shown in standard dynamic range."], colors=("#1f2326", "#000000", "#ebaf00")),
    dict(id="jellyfin", name="Jellyfin", kind="flatpak", ref="org.jellyfin.JellyfinDesktop", category="video", description="Your own films, series and music from a Jellyfin server.",
         limitations=["Requires a Jellyfin server."], colors=("#1b2333", "#05070d", "#ffffff")),
    dict(id="chrome", name="Google Chrome", kind="runtime", category="system", description="The browser that streaming apps run in. Downloaded from Google and kept up to date.",
         terms={"name": "Google Chrome and ChromeOS Additional Terms of Service", "url": "https://www.google.com/chrome/terms/"},
         limitations=["Streaming apps do not open without it."], colors=("#2b3a55", "#0c111c", "#ffffff")),
]
logos = json.loads((pathlib.Path(__file__).parent / "logos.json").read_text())
# apps/youtube, apps/spotify and apps/plex (native) and apps/catalog/youtube-player are kept by hand.
for app in APPS:
    d = ROOT / app["id"]
    d.mkdir(parents=True, exist_ok=True)
    (d / "icon.svg").write_text(art(app, 512, 512))
    (d / "banner.svg").write_text(art(app, 1120, 630))
    manifest = {k: v for k, v in app.items() if k != "colors"} | {"icon": "icon.svg", "banner": "banner.svg", "color": app["colors"][0]} | logos.get(app["id"], {})
    (d / "manifest.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
