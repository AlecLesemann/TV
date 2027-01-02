#!/usr/bin/env python3
"""Walks through the Spotify app with remote keys on a headless screen, against stand-ins for Spotify, Soloist and appd.
Run in the builder after a build; needs the packages of apps/player/tests/tv.py. Pictures go to $OUT."""
import json, os, re, stat, sys, tempfile, time, urllib.parse, urllib.request
ROOT = os.path.abspath(os.path.dirname(os.path.abspath(__file__)) + "/../../..")
sys.path[:0] = [ROOT + "/apps/player/tests"]
import dbus.service, tv, fake_spotify
from fake_spotify import Fake

folder = tempfile.mkdtemp(); base = fake_spotify.start(folder); runtimes = tempfile.mkdtemp()
os.environ.update(TVOS_SPOTIFY_API=base + "/v1", TVOS_SPOTIFY_ACCOUNTS=base, TVOS_SOLOIST_URL=base + "/soloist.tar.gz", TVOS_LIBEXEC=ROOT + "/apps/spotify", TVOS_RUNTIMES=runtimes, FAKE_DIR=folder, TVOS_TRACE="1", no_proxy="127.0.0.1", NO_PROXY="127.0.0.1")
home = []


class Apps(tv.Apps):
    @dbus.service.method("org.tvos.Apps1")
    def GoHome(self): home.append(1)


tv.Apps = Apps
t = tv.Tv(tempfile.mkdtemp())
log = lambda: t.log("spotify")
focus = lambda: [l for l in log().splitlines() if "trace focus" in l][-1].split("|", 1)[1]
def expect(text, secs=8):
    try: t.wait(lambda: text in focus(), text, secs)
    except AssertionError: raise AssertionError(f"expected focus on {text!r}; log: " + "\n".join(l for l in log().splitlines() if "trace frame" not in l)[-2500:]) from None
def commands(): return [json.loads(l) for l in open(folder + "/commands")] if os.path.exists(folder + "/commands") else []
def sent(name, **v): t.wait(lambda: any(c["command"] == name and all(c.get(k) == x for k, x in v.items()) for c in commands()), f"{name} {v}", 8); os.remove(folder + "/commands")
def form(): return "http://127.0.0.1:47802" + re.findall(r"trace setup (/\w+)", log())[-1]
def post(o): return json.load(urllib.request.urlopen(urllib.request.Request(form(), json.dumps(o).encode()), timeout=5))
def until(f, what):
    try: return t.wait(f, what, 10)
    except AssertionError as e: raise AssertionError(f"{e}; log: " + "\n".join(l for l in log().splitlines() if "trace frame" not in l)[-2500:]) from None

# Setup on a computer.
t.start("spotify", {}); expect("Not now"); t.shot("sp-1-setup")
assert b"Soloist key" in urllib.request.urlopen(form()).read()
assert "Client ID" in post({"client": "short", "player": "key-123456789"})["problem"]
secret = "fedcba9876543210fedcba9876543210"                                               # the app's client secret, which people paste by mistake
s = post({"client": "0123456789abcdef0123456789abcdef", "player": secret}); assert not s["keys"] and "client secret" in s["problem"], s
s = post({"client": "0123456789abcdef0123456789abcdef", "player": secret}); assert s["keys"] and not s["problem"], s
q = dict(urllib.parse.parse_qsl(urllib.parse.urlparse(s["url"]).query)); Fake.challenge = q["code_challenge"]
assert q["redirect_uri"] == "http://127.0.0.1:47802/callback" and q["code_challenge_method"] == "S256"
assert "older attempt" in post({"callback": "http://127.0.0.1:47802/callback?code=C&state=wrong"})["problem"]
t.shot("sp-2-signin")
post({"callback": f"http://127.0.0.1:47802/callback?code=C&state={q['state']}"}); until(lambda: post({})["signedIn"], "the sign-in")
until(lambda: os.path.exists(runtimes + "/soloist/soloist"), "the player's download")
# Spotify refuses that key: the TV says so, and only that key is replaced.
expect("Change the player key"); t.shot("sp-2b-refused", 1); t.keys("ok"); expect("Not now"); t.shot("sp-2c-newkey", 1)
s = post({}); assert not s["keys"] and s["client"] and s["signedIn"], s
s = post({"client": "", "player": "key-123456789"}); assert s["keys"] and s["signedIn"] and not s["problem"], s
state = t.env["TVOS_STATE_DIR"]
assert stat.S_IMODE(os.stat(state + "/spotify-keys.json").st_mode) == 0o600
time.sleep(1.5); t.shot("sp-3-pair")
open(folder + "/paired", "w").close(); expect("Album 0"); t.shot("sp-4-home", 1.5)

# Home: an album, and a song in it, which must play inside the album.
t.keys("ok"); expect("Play"); t.shot("sp-5-album", 1); t.keys("down"); expect("Song 0"); t.keys("down down ok")
until(lambda: any(c[1] == "/v1/me/player/play" for c in Fake.calls), "play")
b = json.loads([c for c in Fake.calls if c[1] == "/v1/me/player/play"][-1][3]); assert b == {"context_uri": "spotify:album:0", "offset": {"uri": "spotify:track:2"}}, b
sent("activate"); expect("Pause"); t.shot("sp-6-now", 1)
t.keys("ok"); sent("pause"); expect("Pause" if "Pause" in focus() else "Play"); t.keys("playpause"); sent("play")
t.keys("right ok"); sent("skip_next"); t.keys("right ok"); sent("set_repeat_context", enabled=True); t.keys("right ok"); until(lambda: Fake.saved, "the saved song")
t.keys("left down"); expect("Song"); t.shot("sp-7-queue", 1); t.keys("right ok"); sent("skip_next")
t.keys("ff"); sent("seek")

# Leaving while it plays keeps the player, and another app's video pauses it.
t.keys("back back back"); expect("Home"); t.keys("back"); until(lambda: home, "the home screen"); assert t.app.poll() is None
t.apps.ForegroundChanged(""); time.sleep(.5); assert not any(c["command"] == "pause" for c in commands())
t.apps.ForegroundChanged("youtube"); sent("pause"); t.apps.ForegroundChanged("spotify")

# Library: liked songs beyond the first page, and a playlist that may not be listed.
t.keys("down"); expect("Your Library"); t.keys("ok"); expect("Liked Songs"); t.shot("sp-8-library", 1)
t.keys("ok"); expect("Play"); t.keys("down"); expect("Song 0"); paged = lambda: any(c[1] == "/v1/me/tracks" and c[2]["offset"] == "50" for c in Fake.calls)
for _ in range(6): paged() or t.hold("down", 3500)
until(paged, "the second page")
t.keys("back right right"); expect("Playlist 2"); t.keys("ok"); expect("Play"); t.shot("sp-9-unlisted", 1); t.keys("ok"); sent("play", uri="spotify:playlist:2"); t.keys("back back")
t.keys("up right ok"); time.sleep(1); t.keys("down"); expect("Album 1")

# A search from the home screen, an artist, and the menu.
t.apps.OptionsReceived("spotify", '{"url": "https://open.spotify.com/search/daft%20punk"}'); expect("Song 1"); t.shot("sp-10-search", 1)
assert [c for c in Fake.calls if c[1] == "/v1/search"][-1][2]["q"] == "daft punk"
t.keys("menu"); time.sleep(1); t.shot("sp-11-menu"); t.keys("back down ok"); expect("Song 1"); t.shot("sp-12-artist", 1); t.keys("up"); expect("Play"); t.keys("right ok"); sent("play", uri="spotify:artist:1")
t.shot("sp-13-artist-now", .5)

# Started again: still signed in, and an expired player is renewed by itself.
t.app.terminate(); t.app.wait(); open(folder + "/expired", "w").close(); n = sum(c[1] == "/soloist.tar.gz" for c in Fake.calls)
t.start("spotify", {}); expect("Album 0", 15); assert sum(c[1] == "/soloist.tar.gz" for c in Fake.calls) == n + 1
# Spotify ends the sign-in after 6 months.
Fake.refresh = "other"; t.app.terminate(); t.app.wait(); n = log().count("trace setup"); t.start("spotify", {}); until(lambda: log().count("trace setup") > n, "the setup page"); expect("Not now"); assert "6 months" in post({})["problem"]; t.shot("sp-14-again")
bad = [l for l in log().splitlines() if any(w in l for w in ("TypeError", "ReferenceError", "is not defined", "Unable to assign", "Unknown icon", "Binding loop", "non-existent"))]
assert not bad, bad[:8]
print("ok")
