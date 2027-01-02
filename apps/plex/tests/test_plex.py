#!/usr/bin/env python3
"""Walks through the Plex app with remote keys on a headless screen, with the real media service and player, against a
stand-in for plex.tv and a server. Run in the builder after a build; needs the packages of apps/player/tests/tv.py.
Pictures go to $OUT."""
import os, sys, tempfile, time
ROOT = os.path.abspath(os.path.dirname(os.path.abspath(__file__)) + "/../../..")
sys.path[:0] = [ROOT + "/apps/player/tests"]
import tv, fake_plex
from fake_plex import Fake

os.environ.update(TVOS_PLEX_TV=fake_plex.start(tempfile.mkdtemp()), TVOS_TRACE="1", no_proxy="127.0.0.1", NO_PROXY="127.0.0.1")
t = tv.Tv(tempfile.mkdtemp())
focus = lambda app="plex": [l for l in t.log(app).splitlines() if "trace focus" in l][-1].split("|", 1)[1]
def told(e, app): return AssertionError(f"{e}; log: " + "\n".join(l for l in t.log(app).splitlines() if "trace frame" not in l and "key-to-frame" not in l)[-1800:])
def expect(text, secs=8, app="plex"):
    try: t.wait(lambda: text in focus(app), f"focus on {text!r}", secs)
    except AssertionError as e: raise told(e, app) from None
def until(f, what, app="plex"):
    try: return t.wait(f, what, 12)
    except AssertionError as e: raise told(e, app) from None
def called(path, **q): return any(c[0] == path and all(c[1].get(k) == v for k, v in q.items()) for c in Fake.calls)
def launched():
    until(lambda: tv.Apps.launched, "a launch"); return tv.Apps.launched.pop()[1]

# No server: what is needed, then an account without one, then one with a server.
t.start("plex", {}); expect("Connect"); t.shot("px-01-welcome", 1)
Fake.servers, Fake.pin = False, True
t.keys("ok"); time.sleep(.6); t.shot("px-02-code"); expect("Try again", 10); t.shot("px-03-noserver")
Fake.servers = True
t.keys("ok"); until(lambda: called("/hubs"), "the start page")

# Home.
expect("The Long Orbit", 10); time.sleep(1.5); t.shot("px-04-home")
t.keys("ok"); assert launched()["media"].endswith(":101")
t.keys("down"); expect("Harbour Lights"); t.keys("down"); expect("Season 2"); t.shot("px-05-home-down", 1); t.keys("up")

# A film: details, watched, cast, related.
t.keys("ok"); expect("Play"); until(lambda: called("/hubs/metadata/100/related"), "the details"); t.shot("px-06-film", 1.5)
t.keys("right"); expect("Mark as watched"); t.keys("ok"); until(lambda: "100" in Fake.seen, "the mark"); expect("Watched"); t.keys("ok"); until(lambda: "100" not in Fake.seen, "no mark")
t.keys("down"); expect("Actor 1"); t.shot("px-07-cast", 1); t.keys("ok"); until(lambda: called("/library/sections/1/all", actor="900"), "the actor's films"); expect("Harbour Lights"); t.keys("back"); expect("Actor 1"); t.keys("up back"); expect("Harbour Lights")

# The rest of a row.
t.hold("right", 2500); expect("See all"); t.keys("ok"); expect("Driftwood"); t.keys("back"); expect("See all")

# Libraries on the rail, sorting and filtering.
t.keys("back"); expect("Home"); t.shot("px-08-rail", .5); t.keys("down"); expect("Films"); t.keys("ok"); expect("The Long Orbit"); t.shot("px-09-films", 1)
t.keys("up"); expect("For you"); t.keys("right ok"); until(lambda: called("/library/sections/1/all", sort="titleSort"), "all films"); t.keys("down"); expect("A Quiet Engine"); t.shot("px-10-all", 1)
Fake.seen.add("121")
t.keys("up right right right"); expect("Not watched yet"); t.keys("ok"); until(lambda: called("/library/sections/1/all", unwatched="1"), "the filter"); Fake.seen.clear()
t.keys("ok left"); expect("By title"); t.keys("ok down ok"); until(lambda: called("/library/sections/1/all", sort="addedAt:desc"), "the order"); t.keys("down"); expect("Driftwood")
t.keys("down left"); t.keys("left"); expect("Films")                                # from the first column to the rail, not to the row above
t.keys("right up up"); expect("All"); t.keys("right ok down"); expect("Sea stories"); t.keys("ok"); expect("Harbour Lights"); t.keys("back")

# A series: the next episode, the list of episodes.
t.keys("back down"); expect("Series"); t.keys("ok"); expect("Station Eleven North"); t.keys("ok"); expect("Play S1 E1"); t.shot("px-11-show", 1.5); t.keys("ok"); assert launched()["media"].endswith(":3011")
t.keys("right"); expect("Episodes"); t.keys("ok"); expect("Chapter 1"); t.shot("px-12-episodes", 1); t.keys("menu"); time.sleep(.5); t.shot("px-13-menu"); t.keys("back back back")

# Music, search, account.
t.keys("back down"); expect("Music"); t.keys("ok up right ok down"); expect("Album 1"); t.shot("px-14-music", 1); t.keys("ok"); expect("Track 1"); t.keys("back")
t.keys("back up up up up"); expect("Search"); t.keys("ok"); t.keys("m o o n"); until(lambda: called("/hubs/search", query="moon"), "the search"); time.sleep(.5)
t.keys("right right right right right right"); expect("The Second Moon"); t.shot("px-15-search", 1)
t.keys("back"); t.keys("down down down down down ok"); expect("Attic PC"); t.shot("px-16-account", 1)

t.keys("back"); expect("Account"); t.keys("back"); expect("Home"); t.keys("ok"); expect("The Long Orbit")

# Opened by a search result of the home screen.
t.apps.OptionsReceived("plex", '{"media": "%s"}' % [i for i in t.media("ContinueWatching", 10)][0]["source"].join(["r:", ":103"])); expect("Play"); t.keys("back")

# The player: skipping the intro, and the next episode at the credits.
first = [i for i in t.media("ContinueWatching", 10)][0]["source"]
t.start("player", {"media": f"r:{first}:3011"}); expect("Skip intro", 15, "player"); t.shot("px-17-intro"); t.keys("ok")
until(lambda: any(c[0] == "/:/timeline" for c in Fake.calls), "progress", "player"); time.sleep(1)
t.keys("right right right right", .25); expect("Next episode", 15, "player"); t.shot("px-18-credits"); t.keys("ok")
until(lambda: "3011" in Fake.seen, "the episode marked as watched", "player"); assert "3011" not in Fake.offsets, Fake.offsets
until(lambda: called("/library/metadata/3012", includeMarkers="1"), "the next episode", "player"); time.sleep(1)
for _ in range(3): t.app.poll() is not None or t.keys("back", 1)
assert t.app.poll() is not None, "the player did not close"

# The server goes away and comes back.
Fake.down = True
def away(value):
    t.media("Scan", ""); time.sleep(.4)
    return [s for s in t.media("Sources") if s["kind"] == "plex"][0]["available"] is value
until(lambda: away(False), "the loss"); time.sleep(1); t.shot("px-19-away"); expect("Try again"); Fake.down = False
until(lambda: away(True), "the return"); expect("The Long Orbit" if "101" in Fake.offsets else "Harbour")

bad = [l for a in ("plex", "player") for l in t.log(a).splitlines() if any(w in l for w in ("TypeError", "ReferenceError", "Binding loop", "Unable to assign", "is not a function", "Cannot read"))]
assert not bad, bad[:8]
print("ok")
