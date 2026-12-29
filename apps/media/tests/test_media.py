#!/usr/bin/env python3
"""Walks through the library app with remote keys on a headless screen."""
import os, shutil, subprocess, sys, tempfile, time, unittest
ROOT = os.path.abspath(os.path.dirname(os.path.abspath(__file__)) + "/../../..")
sys.path[:0] = [ROOT + "/apps/player/tests", ROOT + "/services/mediad/tests"]
argv, sys.argv = sys.argv, sys.argv[:1]
import tv, integration as servers
sys.argv = argv


class Library(unittest.TestCase):
    def setUp(self): t.apps.launched.clear()
    def tearDown(self):
        if t.app.poll() is None: t.app.kill(); t.app.wait()
        errors = [l for l in t.log("media").splitlines() if any(w in l for w in ("TypeError", "ReferenceError", "is not defined", "Unable to assign", "Unknown icon", "Binding loop", "non-existent"))]
        self.assertEqual(errors[:5], [])
    def launched(self):
        t.wait(lambda: t.apps.launched, "a launch")
        return t.apps.launched.pop()

    def cards(self, shot, x, y, w, h):
        """Whether artwork is drawn there: the dark backdrop alone has no bright pixels."""
        raw = subprocess.run(["ffmpeg", "-v", "error", "-i", shot, "-vf", f"crop={w}:{h}:{x}:{y}", "-f", "rawvideo", "-pix_fmt", "gray", "-"], stdout=subprocess.PIPE, check=True).stdout
        return sum(p > 90 for p in raw) / len(raw)

    def test_1_home_and_back(self):
        t.start("media", {}); time.sleep(2.5); shot = t.shot("library", 0)
        self.assertGreater(self.cards(shot, 96, 230, 200, 300), 0.2, "no artwork in the first row")
        t.keys("ok")
        app, o = self.launched()
        self.assertEqual((app, t.media("Get", o["media"])["title"]), ("player", "Test Pattern"))
        t.keys("down ok"); time.sleep(1.2); t.shot("library-show", 0)
        t.keys("ok")
        app, o = self.launched()
        self.assertEqual((t.media("Get", o["media"])["title"], o["parent"]), ("Episode 1", "season:1:Bars"))
        t.keys("back"); time.sleep(0.6); t.keys("menu"); time.sleep(0.6); t.shot("library-menu", 0)
        t.keys("back back"); t.wait(lambda: t.app.poll() is not None, "the app to close")
        self.assertEqual(t.app.returncode, 0)

    def test_2_album(self):
        album = t.items("cat:music")[0]
        t.start("media", {"media": album["id"]}); time.sleep(2.5); t.shot("library-album", 0)
        t.keys("down ok")
        app, o = self.launched()
        self.assertEqual((t.media("Get", o["media"])["title"], o["parent"]), ("Tone 440", album["id"]))
        t.keys("left right ok")
        self.assertTrue(self.launched()[1]["shuffle"])

    def test_3_large_folder(self):
        t.start("media", {"media": "d:local:Photos/Many"}); time.sleep(2.5); t.shot("library-grid", 0)
        t.hold("down", 3500); time.sleep(1.5); t.shot("library-grid-end", 0)
        t.keys("ok")
        o = self.launched()[1]
        n = int(t.media("Get", o["media"])["title"].split()[-1])
        self.assertGreater(n, 60)                           # beyond the first page
        t.keys("up ok")
        self.assertEqual(int(t.media("Get", self.launched()[1]["media"])["title"].split()[-1]), n - 4 if n % 4 or n < 300 else n - 4)
        t.apps.OptionsReceived("media", '{"page": "sources"}'); time.sleep(1); t.shot("library-places", 0)

    def test_4_add_jellyfin(self):
        port = servers.serve(servers.Jellyfin)
        t.start("media", {"page": "sources"}); time.sleep(1.5)
        t.keys("down ok"); time.sleep(0.6); t.shot("library-add", 0)
        t.keys("ok"); time.sleep(4); t.shot("library-servers", 0)
        t.keys("ok"); time.sleep(0.6)
        subprocess_type(f"127.0.0.1:{port}"); time.sleep(0.3); t.keys("Tab"); time.sleep(0.8)
        t.keys("ok"); time.sleep(1); t.shot("library-code", 0)
        servers.Server.quick = True
        t.wait(lambda: any(s["kind"] == "jellyfin" and s["available"] for s in t.media("Sources")), "the server")
        time.sleep(1); t.shot("library-connected", 0)
        t.keys("ok back"); time.sleep(1.5); t.shot("library-home-server", 0)
        sid = next(s["id"] for s in t.media("Sources") if s["kind"] == "jellyfin")
        t.apps.OptionsReceived("media", '{"media": "%s"}' % t.items("src:" + sid)[0]["id"]); time.sleep(1.5); t.shot("library-posters", 0)
        t.media("RemoveSource", sid)


def subprocess_type(text):
    import subprocess
    subprocess.run(["wtype", text], env=t.env, check=True)


if __name__ == "__main__":
    media = os.environ.get("TVOS_SAMPLES") or tempfile.mkdtemp(prefix="tvsamples")
    if not os.path.exists(media + "/Videos"): tv.make_media(media)
    many = media + "/Photos/Many"
    if not os.path.exists(many):
        os.makedirs(many)
        tv.ff(many + "/photo %03d.jpg", "-f", "lavfi", "-i", "testsrc=size=320x240:rate=25:duration=12.2")
    servers.T = tempfile.mkdtemp()
    tv.ff(servers.T + "/art.jpg", "-f", "lavfi", "-i", "gradients=size=400x600:c0=teal:c1=navy:n=2", "-frames:v", 1)
    t = tv.Tv(media)
    try:
        t.wait(lambda: t.items("cat:music")[0]["title"] == "Waves" and not t.media("Sources")[0]["scanning"], "the scan", 90)
        ok = unittest.main(exit=False, warnings="ignore").result.wasSuccessful()
    finally:
        t.close(); shutil.rmtree(servers.T)
        if not os.environ.get("TVOS_SAMPLES"): shutil.rmtree(media, ignore_errors=True)
    sys.exit(not ok)
