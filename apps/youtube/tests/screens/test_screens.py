#!/usr/bin/env python3
"""Walks through the YouTube app with remote keys on a headless screen, against stand-ins for YouTube and appd.
Run in the builder after a build; needs the packages of apps/player/tests/tv.py. Pictures go to $OUT.
usage: test_screens.py [youtube|aurora]      which look to walk through"""
import json, os, re, sys, tempfile, time, urllib.error, urllib.request
ROOT = os.path.abspath(os.path.dirname(os.path.abspath(__file__)) + "/../../../..")
sys.path[:0] = [ROOT + "/apps/player/tests"]
import dbus.service, tv, fake_youtube

api = fake_youtube.start()
os.environ.update(TVOS_YOUTUBE_API=api, TVOS_YOUTUBE_OAUTH=api, TVOS_TRACE="1")
closed = []
LOOK = (sys.argv[1:] or ["youtube"])[0]; TV = LOOK == "youtube"; CARD = "TubeTile" if TV else "TubeCard"


class Apps(tv.Apps):
    @dbus.service.method("org.tvos.Apps1", in_signature="s", out_signature="s")
    def Get(self, i): return json.dumps({"id": str(i), "state": "stopped", "installed": True})
    @dbus.service.method("org.tvos.Apps1", in_signature="s")
    def Close(self, i): closed.append(str(i))


tv.Apps = Apps
media = tempfile.mkdtemp(); t = tv.Tv(media)
focus = lambda: [l for l in t.log("youtube").splitlines() if "trace focus" in l][-1].split("|", 1)[1]
def expect(text, secs=6):
    try: t.wait(lambda: text in focus(), text, secs)
    except AssertionError: raise AssertionError(f"expected focus on {text!r}; log: " + t.log("youtube")[-1500:]) from None
def event(**e): urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:47800/event", json.dumps(e).encode(), {"Host": "player.localhost:47800", "Origin": "http://player.localhost:47800"}))
def launched(): return t.wait(lambda: t.apps.launched, "a launch") and t.apps.launched.pop(0)

os.makedirs(t.dir + "/state/profiles/default/apps/youtube"); json.dump({"style": LOOK}, open(t.dir + "/state/profiles/default/apps/youtube/look.json", "w"))
t.start("youtube", {}); expect("Type it here"); t.shot("yt-1-setup")
t.keys("ok"); time.sleep(.5); t.shot("yt-2-typing"); t.keys("back"); expect("Type it here")
# The form on the home network: the sender must get its answer, although taking the values closes the form.
form = "http://127.0.0.1:47801" + re.findall(r"trace setup (/\w+)", t.log("youtube"))[-1]
def submit(secret): return urllib.request.urlopen(urllib.request.Request(form, json.dumps({"id": "123456789012-abcdefghijklmnopqrstuvwxyz012345.apps.googleusercontent.com", "secret": secret}).encode()), timeout=5).status
try: submit("PASTE-THE-CLIENT-SECRET-HERE"); raise AssertionError("took the placeholder")
except urllib.error.HTTPError as e: assert e.code == 400, e
assert submit("not-a-real-secret-0123456789") == 200
expect("New code"); t.app.kill(); t.app.wait()
t.start("youtube", {}); expect("New code"); t.shot("yt-3-signin", 1.5)
fake_youtube.Fake.approved = True
t.wait(lambda: CARD in focus(), "home", 10); t.shot("yt-4-home", 1.5)
t.keys("down right right"); t.shot("yt-5-home-row"); first = focus()
t.keys("menu"); expect("Play"); t.shot("yt-6-menu"); t.keys("back"); expect(first.split("|")[1][:12])
t.keys("ok"); assert launched() == ("youtube-player", {}), "player"; time.sleep(.3)
# As the player page: read the commands, ask for what is below the video, open one of those, then go to the channel.
page = urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:47800/commands", headers={"Host": "player.localhost:47800", "Sec-Fetch-Site": "same-origin"}), timeout=10)
def command(kind):
    for line in page:
        if line.startswith(b"data: "):
            c = json.loads(line[6:]); assert c["type"] == kind, c; return c
video = command("play")["video"]; event(type="more", id=video["id"]); more = command("more")
assert more["id"] == video["id"] and [r["title"] for r in more["rows"]] == ["Up next", "More from " + video["channel"]] and all(i["title"] and i["image"] for r in more["rows"] for i in r["items"]), more
assert video["likes"] and not more["liked"] and more["comments"], more
event(type="like", id=video["id"], on=True); said = command("liked"); assert said["on"] and not said["problem"] and fake_youtube.Fake.liked == {video["id"]: "like"}, said
event(type="comments", id=video["id"], parent="", page=""); said = command("comments"); assert "API key" in said["problem"] and not said["items"], said
event(type="open", id=video["id"], row=1, index=2); chosen = command("play")["video"]
assert chosen["title"] == more["rows"][1]["items"][2]["title"] and chosen["hasPrevious"], chosen
event(type="channel", id=chosen["id"]); assert launched() == ("youtube", {}), "return to the channel"
t.wait(lambda: CARD in focus() and "ago" in focus() and focus().split("|")[1][:12] != first.split("|")[1][:12], "the channel's videos"); t.shot("yt-14-channel-from-player"); t.keys("back"); expect(first.split("|")[1][:12])
page.close(); t.keys("ok"); assert launched() == ("youtube-player", {}), "player again"; time.sleep(.3)
event(type="left"); assert launched() == ("youtube", {}), "return"; time.sleep(.3)
expect(first.split("|")[1][:12])
t.keys("left left left"); expect("Home"); t.shot("yt-7-rail"); t.keys("down ok"); t.wait(lambda: CARD in focus(), "subscriptions"); t.shot("yt-8-subscriptions", 1.5)
t.keys("ok"); t.wait(lambda: CARD in focus() and "ago" in focus(), "a video of the channel"); t.shot("yt-9-channel"); top = focus(); t.keys("down down down right"); assert focus() != top; t.shot("yt-10-channel-down"); t.keys("back"); t.wait(lambda: "Channel" in focus(), "channel card")
t.keys("back down ok"); time.sleep(1.5); t.shot("yt-11-library")
t.keys("back up up up up ok" if TV else "back down ok"); expect("Premium"); t.shot("yt-12-account")
t.keys("down ok"); time.sleep(.5); t.shot("yt-12b-other-look"); t.keys("ok"); time.sleep(.3)
# An API key for comments, given on the home network like the client.
t.keys("down ok"); expect("Type it here"); t.shot("yt-12c-key"); form = "http://127.0.0.1:47801" + re.findall(r"trace setup (/\w+)", t.log("youtube"))[-1]
def key(k): return urllib.request.urlopen(urllib.request.Request(form, json.dumps({"id": "", "secret": "", "key": k}).encode()), timeout=5).status
try: key("nonsense"); raise AssertionError("took nonsense")
except urllib.error.HTTPError as e: assert e.code == 400, e
assert key("AIza" + "x" * 35) == 200; expect("Comments"); t.shot("yt-12d-account"); t.keys("up")
t.keys("back down ok" if TV else "back up up up up ok"); time.sleep(.5); expect("Keyboard")
# With the arrows only, as on a remote: every key of the on-screen keyboard is reached, and it ends at Search.
t.keys("right right ok left left ok down down down right ok"); t.keys("down down down down"); expect("Search"); t.keys("ok"); t.wait(lambda: CARD in focus(), "results")
words = [c[1]["q"] for c in fake_youtube.Fake.calls if c[0] == "/search"]; assert words[-1] == "cat", words; t.shot("yt-13-search", 1.5)
t.keys("right right"); t.keys("left left" if TV else "left left left"); t.wait(lambda: "Keyboard" in focus(), "keyboard")
t.keys("back back"); time.sleep(.3); expect("Home"); t.keys("back"); t.wait(lambda: t.app.poll() is not None, "the app to close"); assert "youtube-player" in closed
bad = [l for l in t.log("youtube").splitlines() if "trace" not in l and any(w in l for w in ("Error", "not defined", "Unable to assign", "Unknown icon", "Binding loop", "non-existent", "Cannot"))]
assert not bad, "\n".join(bad[:10])
print("screens: passed")
