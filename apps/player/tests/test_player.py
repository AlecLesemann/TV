#!/usr/bin/env python3
"""Plays generated media in the real player on a headless screen, controlled by remote keys."""
import os, shutil, sys, tempfile, time, unittest
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import subprocess, tv


def picture():
    """(width, height, pixel function) of the screen."""
    d = subprocess.run(["grim", "-t", "ppm", "-"], env=t.env, capture_output=True, check=True).stdout
    h = d.split(b"\n", 3)
    w, ht = map(int, h[1].split())
    return w, ht, lambda x, y: tuple(h[3][(y * w + x) * 3:][:3])


def bars():
    """The test pattern's colour bars, away from its moving parts: red, green, yellow."""
    p = picture()[2]
    return p(150, 1000)[0] > 200 and p(150, 1000)[1] < 60 and p(480, 1000)[1] > 200 and p(480, 1000)[0] < 60 and min(p(800, 1000)[:2]) > 200


class Player(unittest.TestCase):
    def setUp(self): t.apps.launched.clear()
    def tearDown(self):
        if t.app.poll() is None: t.app.kill(); t.app.wait()
        t.power.forget()
        errors = [l for l in t.log("player").splitlines() if any(w in l for w in ("TypeError", "ReferenceError", "is not defined", "Unable to assign", "Unknown icon", "Binding loop"))]
        self.assertEqual(errors, [])
    def item(self, parent, title): return next(i for i in t.items(parent) if i["title"] == title)
    def open(self, i, **o): return t.start("player", {"media": i["id"], **o})
    def pos(self, i): return t.media("Get", i["id"])["position_ms"] / 1000
    def leaves(self): t.wait(lambda: t.app.poll() is not None, "the player to close"); self.assertEqual(t.app.returncode, 0)

    def test_1_controls_and_resume(self):
        film = self.item("cat:movies", "Test Pattern")
        self.open(film)
        t.wait(bars, "the picture")
        t.wait(lambda: t.power.held, "the screensaver to be held off")
        t.keys("ok"); time.sleep(0.4)                        # pause
        t.wait(lambda: not t.power.held, "the screensaver to be allowed while paused")
        t.shot("video-paused")
        self.assertTrue(picture()[2](960, 540) != (0, 0, 0) and sum(picture()[2](480, 540)) > 150)  # still behind the controls
        t.keys("right")                                      # focus moves to "Start over", no seek
        t.keys("playpause"); t.keys("back"); time.sleep(0.5)
        self.assertIsNone(t.app.poll())                      # Back only hid the controls
        t.keys("ff ff ff", 0.1); time.sleep(1.2)             # 3 x 30 s in one go
        t.shot("video-seek", 0)
        t.keys("ok")
        at = t.wait(lambda: self.pos(film), "the position to be saved", 6)
        self.assertTrue(89 < at < 105, at)
        t.keys("back"); self.leaves()
        self.assertEqual([i["title"] for i in t.media("ContinueWatching", 5)], ["Test Pattern"])
        # Again: continues where it stopped.
        self.open(film); t.wait(bars, "the picture"); time.sleep(1)
        t.shot("video-resumed", 0)
        t.keys("ok"); time.sleep(0.5)
        self.assertTrue(at <= self.pos(film) < at + 12, (at, self.pos(film)))
        # Already running: told to start from the beginning.
        t.apps.OptionsReceived("player", '{"media": "%s", "restart": true}' % film["id"])
        time.sleep(2.5); t.keys("stop"); self.leaves()
        self.assertEqual(self.pos(film), 0)

    def test_2_tracks(self):
        film = self.item("cat:movies", "Test Pattern")
        t.set("subtitles.enabled", False)
        t.env["TVOS_MPV_LOG"] = "v"
        self.addCleanup(t.env.pop, "TVOS_MPV_LOG")
        self.open(film, restart=True); t.wait(bars, "the picture"); time.sleep(0.5)
        white = lambda top, level=235: sum(min(px(x, y)) > level for px in [picture()[2]] for x in range(700, 1220, 3) for y in range(top, top + 100, 4))
        self.assertLess(white(740) + white(920), 50)
        t.keys("up right right ok"); time.sleep(0.6); t.shot("subtitle-menu", 0)
        t.keys("down down ok")
        t.wait(lambda: white(740, 140) > 50, "subtitles above the controls"); t.shot("subtitle-raised", 0)
        t.keys("back")
        t.wait(lambda: white(740, 140) < 50 and white(920) > 50, "subtitles at the bottom"); t.shot("subtitle-french", 0)
        lang = t.media  # settings were remembered for the next video
        import dbus, json
        s = dbus.Interface(t.bus.get_object("org.tvos.Settings1", "/org/tvos/Settings1", introspect=False), "org.tvos.Settings1")
        self.assertEqual([json.loads(s.Get(k, signature="s")) for k in ("subtitles.enabled", "subtitles.language")], [True, "fra"])
        t.keys("up right right right ok"); time.sleep(0.5); t.keys("down ok")
        t.wait(lambda: json.loads(s.Get("audio.language", signature="s")) == "fra", "the audio language to be remembered", 6)
        t.keys("menu"); time.sleep(0.5); t.shot("video-options", 0)
        t.keys("back"); time.sleep(0.3)
        self.assertIsNone(t.app.poll())
        t.set("subtitles.enabled", False)

    def test_2b_fast_keys(self):
        """No key is lost, however fast they come."""
        import json
        t.set("subtitles.enabled", False)
        self.open(self.item("cat:movies", "Test Pattern"), restart=True); t.wait(bars, "the picture"); time.sleep(0.5)
        k = lambda names: [x for n in names.split() for x in ("-k", tv.KEYS[n])]
        subprocess.run(["wtype", *k("up right right ok down down ok")], env=t.env, check=True)
        t.wait(lambda: json.loads(t.get("subtitles.enabled")) is True, "the subtitles to be on", 6)
        self.assertEqual(json.loads(t.get("subtitles.language")), "fra")
        t.set("subtitles.enabled", False)

    def test_3_formats(self):
        folder = next(i for i in t.items("d:local:Videos") if i["title"] == "Formats")
        for i in t.items(folder["id"]):
            if i["title"] == "damaged": continue
            with self.subTest(i["title"]):
                self.open(i); t.wait(bars, i["title"] + " picture", 12)
                t.wait(lambda: t.app.poll() is not None, "the end of " + i["title"], 20)   # plays to the end and closes
                self.assertEqual(t.app.returncode, 0)
                self.assertTrue(t.media("Get", i["id"])["watched"])

    def test_4_damaged_file(self):
        self.open(self.item("d:local:Videos/Formats", "damaged")); time.sleep(2.5)
        t.shot("damaged", 0)
        self.assertIsNone(t.app.poll())
        t.keys("ok"); self.leaves()
        t.start("player", {"media": "f:none"}); time.sleep(2); t.keys("back"); self.leaves()

    def test_5_asleep_after_the_episode(self):
        e1, e2 = t.items("season:1:Bars")
        import dbus
        power = dbus.Interface(t.bus.get_object("org.tvos.Power1", "/org/tvos/Power1"), "org.tvos.Power1")
        self.open(e1); t.wait(bars, "the picture"); power.SleepAfterVideo(True)
        t.keys("ff ff ff ff ff ff ff", 0.08); self.leaves(); power.SetSleepTimer(0)
        self.assertEqual(t.media("Recent", 1)[0]["id"], e1["id"])

    def test_5_next_episode(self):
        e1, e2 = t.items("season:1:Bars")
        self.open(e1); t.wait(bars, "the picture")
        t.keys("ff ff ff ff ff ff ff", 0.08); time.sleep(3.5)  # beyond the end: lands just before it
        t.shot("next-episode", 0)
        t.keys("ok"); time.sleep(2.5)
        t.keys("ok"); time.sleep(0.5)
        self.assertTrue(t.media("Get", e1["id"])["watched"])
        self.assertEqual(t.media("Recent", 1)[0]["id"], e2["id"])
        t.apps.ForegroundChanged("youtube"); time.sleep(0.3)
        t.apps.ForegroundChanged("player")
        t.keys("back"); self.leaves()

    def test_6_music(self):
        album = t.items("cat:music")[0]
        songs = t.items(album["id"])
        self.open(songs[0], parent=album["id"]); time.sleep(3)
        t.shot("music", 0)
        t.apps.ForegroundChanged("")                          # the home screen in front: plays on
        t.wait(lambda: t.media("Recent", 1)[0]["title"] == "Tone 440", "the next song")
        self.assertTrue(t.power.held)
        t.apps.ForegroundChanged("netflix"); time.sleep(0.5)   # another app: pauses
        self.assertFalse(t.power.held)
        t.apps.ForegroundChanged("player")
        t.keys("ok"); time.sleep(0.4); self.assertTrue(t.power.held)
        t.keys("next"); t.wait(lambda: t.media("Recent", 1)[0]["title"] == "Tone 550", "the song after that", 6)
        t.keys("back"); self.leaves()
        self.assertNotIn("Tone 550", [i["title"] for i in t.media("ContinueWatching", 20)])

    def test_6b_songs_of_equal_length(self):
        """The player learns the length of every song, also when it equals the one before."""
        import json
        album = t.items("cat:music")[0]
        a, b = [x for x in t.items(album["id"]) if x["title"] in ("Tone 440", "Tone 550")]
        self.open(a, parent=album["id"]); t.wait(lambda: t.media("Recent", 1)[0]["id"] == a["id"], "the first song")
        missed = 0
        for n in range(24):
            x = (b, a)[n % 2]
            t.apps.OptionsReceived("player", json.dumps({"media": x["id"], "parent": album["id"]}))
            try: t.wait(lambda: t.media("Recent", 1)[0]["id"] == x["id"], "song", 1.7)
            except AssertionError: missed += 1
        self.assertEqual(missed, 0)
        t.keys("back"); self.leaves()

    def test_7_photos(self):
        ph = t.items("cat:photos")
        self.open(ph[0], parent="cat:photos"); time.sleep(2.5)
        t.shot("photo", 0)
        a = picture()[2](960, 540), picture()[2](400, 300)
        t.keys("right"); time.sleep(1.8)
        self.assertNotEqual(a, (picture()[2](960, 540), picture()[2](400, 300)))
        t.keys("ok"); time.sleep(1); self.assertTrue(t.power.held)
        t.keys("ok"); time.sleep(0.5); self.assertFalse(t.power.held)
        t.keys("back"); self.leaves()


if __name__ == "__main__":
    media = tempfile.mkdtemp(prefix="tvsamples")
    if os.environ.get("TVOS_SAMPLES"): media = os.environ["TVOS_SAMPLES"]
    if not os.path.exists(media + "/Videos"): tv.make_media(media)
    t = tv.Tv(media)
    try:
        t.wait(lambda: len(t.items("cat:photos")) == 3 and t.items("cat:music")[0]["title"] == "Waves" and not t.media("Sources")[0]["scanning"], "the scan", 60)
        ok = unittest.main(exit=False, warnings="ignore").result.wasSuccessful()
    finally:
        if "-v" in sys.argv: print(t.log("player")[-3000:])
        t.close()
        if not os.environ.get("TVOS_SAMPLES"): shutil.rmtree(media, ignore_errors=True)
    sys.exit(not ok)
