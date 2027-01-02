#!/usr/bin/env python3
"""Runs the real tvos-mediad on private buses against generated media, a fake udisks2, a real DLNA server and
stand-ins for Jellyfin, Plex and plex.tv that follow their public APIs. Usage: integration.py path/to/tvos-mediad"""
import warnings; warnings.simplefilter("ignore")
import dbus, dbus.service, dbus.mainloop.glib, http.server, json, os, re, shutil, signal, subprocess, sys, tempfile, threading, time, unittest, urllib.parse
from gi.repository import GLib

MEDIAD = os.path.abspath(sys.argv.pop(1)) if len(sys.argv) > 1 and not sys.argv[1].startswith("-") else "/work/target/release/tvos-mediad"
T = tempfile.mkdtemp(prefix="mediad-test-")
MEDIA, USB = T + "/media", T + "/usb"
CALLS = []


def ff(out, *args):
    os.makedirs(os.path.dirname(out), exist_ok=True)
    subprocess.run(["ffmpeg", "-v", "error", "-y", *args, out], check=True)


def make_media():
    v = lambda s, size="320x180": ["-f", "lavfi", "-i", f"testsrc2=size={size}:rate=10:duration={s}", "-f", "lavfi", "-i", f"sine=duration={s}"]
    x = ["-c:v", "libx264", "-preset", "ultrafast", "-g", "20", "-c:a", "aac", "-b:a", "32k"]
    ff(MEDIA + "/Videos/Big Test (2010)/Big.Test.2010.1080p.mkv", *v(400), *x)
    for s, e in ((1, 1), (1, 2), (2, 1)):
        ff(f"{MEDIA}/Videos/Shows/Colour Bars/Season {s}/Colour.Bars.S0{s}E0{e}.mkv", *v(200), *x)
    ff(MEDIA + "/Videos/holiday été.mp4", *v(5), *x)
    ff(T + "/art.jpg", "-f", "lavfi", "-i", "color=red:size=300x300", "-frames:v", "1")
    for n in (2, 1):
        ff(f"{MEDIA}/Music/t{n}.mp3", "-f", "lavfi", "-i", "sine=duration=3", "-i", T + "/art.jpg", "-map", "0", "-map", "1", "-c:v", "copy", "-disposition:v", "attached_pic",
           "-metadata", f"title=Tone {n}", "-metadata", "artist=Sine", "-metadata", "album=Waves", "-metadata", f"track={n}/2")
    for n in (1, 2):
        ff(f"{MEDIA}/Photos/IMG_{n}.jpg", "-f", "lavfi", "-i", f"testsrc=size={n}200x800", "-frames:v", "1")
    open(MEDIA + "/Videos/broken.mkv", "wb").write(b"\x1aE\xdf\xa3" + bytes(5000))
    ff(USB + "/Stick Film (2005).mp4", *v(3), *x)


# ---- fake udisks2 ----
UD = "org.freedesktop.UDisks2"


class Udisks(dbus.service.Object):
    def __init__(self, bus):
        self.name, self.bus, self.present, self.mounted, self.options = dbus.service.BusName(UD, bus), bus, False, False, None
        super().__init__(self.name, "/org/freedesktop/UDisks2")

    @dbus.service.method("org.freedesktop.DBus.ObjectManager", out_signature="a{oa{sa{sv}}}")
    def GetManagedObjects(self):
        b = "/org/freedesktop/UDisks2/block_devices/"
        drive = lambda bus, rem: {UD + ".Drive": {"Removable": dbus.Boolean(rem), "MediaRemovable": dbus.Boolean(rem), "ConnectionBus": bus, "Vendor": "Acme", "Model": "Stick"}}
        block = lambda d, u, l, s: {"Drive": dbus.ObjectPath("/org/freedesktop/UDisks2/drives/" + d), "IdUUID": u, "IdLabel": l, "HintSystem": dbus.Boolean(s), "HintIgnore": dbus.Boolean(False)}
        fs = lambda m: {"MountPoints": dbus.Array([dbus.ByteArray(p.encode() + b"\0") for p in m], signature="ay")}
        o = {"/org/freedesktop/UDisks2/drives/disk": drive("", False), b + "sda1": {UD + ".Block": block("disk", "internal", "", True), UD + ".Filesystem": fs(["/"])}}
        if self.present:
            o["/org/freedesktop/UDisks2/drives/stick"] = drive("usb", True)
            o[b + "sdb1"] = {UD + ".Block": block("stick", "AB12-34CD", "HOLIDAY", False), UD + ".Filesystem": fs([USB] if self.mounted else [])}
        return dbus.Dictionary({dbus.ObjectPath(k): v for k, v in o.items()}, signature="oa{sa{sv}}")

    @dbus.service.signal("org.freedesktop.DBus.ObjectManager", signature="oa{sa{sv}}")
    def InterfacesAdded(self, p, i): pass

    @dbus.service.signal("org.freedesktop.DBus.ObjectManager", signature="oas")
    def InterfacesRemoved(self, p, i): pass


class Partition(dbus.service.Object):
    def __init__(self, u):
        self.u = u
        super().__init__(u.name, "/org/freedesktop/UDisks2/block_devices/sdb1")

    @dbus.service.method(UD + ".Filesystem", in_signature="a{sv}", out_signature="s")
    def Mount(self, o): self.u.mounted, self.u.options = True, str(o.get("options")); return USB

    @dbus.service.method(UD + ".Filesystem", in_signature="a{sv}")
    def Unmount(self, o): self.u.mounted = False

    @dbus.service.signal("org.freedesktop.DBus.Properties", signature="sa{sv}as")
    def PropertiesChanged(self, i, c, n): pass


class Profiles(dbus.service.Object):
    active = "p1"

    def __init__(self, bus):
        super().__init__(dbus.service.BusName("org.tvos.Profiles1", bus), "/org/tvos/Profiles1")

    @dbus.service.method("org.tvos.Profiles1", out_signature="s")
    def List(self): return json.dumps([{"id": "p1", "name": "A"}, {"id": "p2", "name": "B"}, {"id": "kid", "name": "K", "kids": True, "max_rating": "PG"}])

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ss", out_signature="v")
    def Get(self, i, p): return self.active

    @dbus.service.signal("org.tvos.Profiles1", signature="s")
    def ActiveChanged(self, id): pass


# ---- stand-ins for media servers ----
class Server(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    quick, pin, down, direct, offset = False, False, False, True, 90_000

    def log_message(self, *a): pass

    def handle_one(self):
        n = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(n) or b"null") if n else None
        u = urllib.parse.urlsplit(self.path)
        q = dict(urllib.parse.parse_qsl(u.query))
        CALLS.append((self.command, u.path, q, body))
        r = (503, "") if Server.down else self.answer(u.path, q, body)
        code, data = r if isinstance(r, tuple) else (200, r)
        data = data if isinstance(data, bytes) else json.dumps(data).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    do_GET = do_POST = handle_one


class Jellyfin(Server):
    def answer(self, p, q, body):
        me = {"AccessToken": "tok-j", "User": {"Id": "u1"}}
        if p == "/System/Info/Public": return {"Id": "srv1", "ServerName": "Den"}
        if p == "/Users/AuthenticateByName": return me if body == {"Username": "ann", "Pw": "pw"} else (401, {})
        if p == "/QuickConnect/Initiate": return {"Secret": "s3", "Code": "123456"}
        if p == "/QuickConnect/Connect": return {"Authenticated": Server.quick}
        if p == "/Users/AuthenticateWithQuickConnect": return me
        if 'Token="tok-j"' not in self.headers.get("Authorization", ""): return (401, {})
        m = {"Id": "m1", "Type": "Movie", "Name": "Quiet Hill", "ProductionYear": 2015, "OfficialRating": "R", "RunTimeTicks": 6e10, "ImageTags": {"Primary": "x"}, "BackdropImageTags": ["y"], "UserData": {"PlaybackPositionTicks": Server.offset * 10000, "Played": False, "LastPlayedDate": "2026-01-01T00:00:00Z"}}
        g = {"Id": "m2", "Type": "Movie", "Name": "Garden Friends", "OfficialRating": "G", "RunTimeTicks": 6e10}
        if p == "/UserViews": return {"Items": [{"Id": "lib", "Type": "CollectionFolder", "CollectionType": "movies", "Name": "Films"}]}
        if p == "/Items": return {"Items": [i for i in (m, g) if q.get("searchTerm", "").lower() in i["Name"].lower()], "TotalRecordCount": 2}
        if p == "/Items/m1": return m
        if p == "/Items/m2": return g
        if "/Images/" in p: return open(T + "/art.jpg", "rb").read()
        if p == "/UserItems/Resume": return {"Items": [m]}
        if p == "/Shows/NextUp": return {"Items": []}
        if p == "/Items/m1/PlaybackInfo":
            s = {"Id": "ms", "SupportsDirectPlay": Server.direct, "MediaStreams": [{"Type": "Subtitle", "IsExternal": True, "DeliveryMethod": "External", "DeliveryUrl": "/sub.srt", "DisplayTitle": "English", "Language": "eng"}]}
            if not Server.direct: s["TranscodingUrl"] = "/videos/m1/master.m3u8?x=1"
            return {"MediaSources": [s], "PlaySessionId": "ps"}
        if p.startswith("/Sessions/Playing"): return {}
        return (404, {})


class Plex(Server):
    def answer(self, p, q, body):
        base = f"http://127.0.0.1:{self.server.server_port}"
        if p == "/api/v2/pins": return {"id": 7, "code": "WXYZ", "authToken": None}
        if p == "/api/v2/pins/7": return {"id": 7, "code": "WXYZ", "authToken": "tok-user" if Server.pin else None}
        if p == "/api/v2/resources": return [{"name": "Loft", "provides": "server", "clientIdentifier": "px", "accessToken": "tok-p", "connections": [{"uri": "http://127.0.0.1:9", "local": True}, {"uri": base, "local": True}]}, {"name": "phone", "provides": "client"}]
        if self.headers.get("X-Plex-Token") != "tok-p": return (401, {})
        mc = lambda **k: {"MediaContainer": k}
        m = {"ratingKey": "50", "type": "movie", "title": "Tall Ship", "year": 1999, "duration": 6000000, "viewOffset": 300000, "lastViewedAt": 1700000000, "thumb": "/t", "Media": [
            {"height": 2160, "width": 3840, "videoCodec": "hevc", "Part": [{"key": "/library/parts/1/4k.mkv", "Stream": [{"streamType": 1, "bitDepth": 10, "frameRate": 24}]}]}]}
        if Server.direct: m["Media"].append({"height": 1080, "width": 1920, "videoCodec": "h264", "Part": [{"key": "/library/parts/2/hd.mkv", "Stream": [{"streamType": 1, "bitDepth": 8, "frameRate": 24}, {"streamType": 3, "key": "/library/streams/9", "displayTitle": "Français", "languageCode": "fra"}]}]})
        if p == "/library/sections": return mc(Directory=[{"key": "1", "type": "movie", "title": "Movies"}])
        if p == "/library/sections/1/all": return mc(totalSize=1, Metadata=[m])
        if p == "/library/metadata/50": return mc(Metadata=[dict(m, librarySectionID=1, rating=8.1, Genre=[{"tag": "Drama"}], Director=[{"tag": "D. One"}], Role=[{"id": 12, "tag": "Ann Actor", "role": "Captain", "thumb": "https://people/1.jpg"}],
                                                                    **({"Marker": [{"type": "intro", "startTimeOffset": 10000, "endTimeOffset": 40000}, {"type": "commercial", "startTimeOffset": 1, "endTimeOffset": 2}]} if q.get("includeMarkers") else {}))])
        show = {"ratingKey": "60", "type": "show", "title": "Long Road", "leafCount": 3, "viewedLeafCount": 1, "viewCount": 5}
        if p in ("/hubs", "/hubs/sections/1"): return mc(Hub=[{"hubIdentifier": "home.continue", "title": "Continue Watching", "Metadata": [m]}, {"hubIdentifier": "home.ondeck", "title": "On Deck", "Metadata": [m]},
            {"hubIdentifier": "recent", "title": "Recently Added", "key": "/library/sections/1/all?sort=addedAt:desc", "more": True, "Metadata": [m, show]}, {"hubIdentifier": "none", "title": "Empty"}])
        if p == "/hubs/metadata/50/related": return mc(Hub=[{"hubIdentifier": "similar", "title": "Similar", "Metadata": [show]}])
        if p == "/library/sections/1/collections": return mc(totalSize=1, Metadata=[{"ratingKey": "70", "type": "collection", "title": "Sea", "childCount": "2"}])
        if p == "/library/collections/70/items": return mc(totalSize=1, Metadata=[m])
        if p == "/library/onDeck": return mc(Metadata=[m])
        if p == "/hubs/search": return mc(Hub=[{"type": "movie", "Metadata": [m]}, {"type": "actor", "Directory": []}])
        if p.startswith("/photo/"): return open(T + "/art.jpg", "rb").read()
        if p in ("/identity", "/:/timeline", "/:/scrobble", "/:/unscrobble"): return mc()
        return (404, {})


def serve(h):
    s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), h)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    return s.server_port


# ---- harness ----
def bus_daemon(kind):
    p = subprocess.Popen(["dbus-daemon", "--session", "--nofork", "--print-address"], stdout=subprocess.PIPE, text=True)
    return p, p.stdout.readline().strip()


class Media:
    def start(self):
        self.p = subprocess.Popen([MEDIAD], env={**os.environ, "TVOS_STATE_DIR": T + "/state", "TVOS_MEDIA_DIR": MEDIA})
        wait(lambda: session.name_has_owner("org.tvos.Media1"), "mediad on the bus")
        self.i = dbus.Interface(session.get_object("org.tvos.Media1", "/org/tvos/Media1", introspect=False), "org.tvos.Media1")

    def stop(self, sig=signal.SIGTERM):
        self.p.send_signal(sig)
        self.p.wait(10)

    def __getattr__(self, n):
        def call(*a, sig={"ReportProgress": "sxxs", "Browse": "suu", "Search": "su", "SearchSource": "ssu", "SetWatched": "sb", "ContinueWatching": "u", "Recent": "u"}):
            r = getattr(self.i, n)(*a, signature=sig.get(n, "s" * len(a)), timeout=40)
            return json.loads(r) if isinstance(r, str) and r[:1] in "[{" else r
        return call

    def items(self, parent=""): return self.Browse(parent, 0, 500)["items"]
    def titles(self, parent=""): return [i["title"] for i in self.items(parent)]
    def source(self, kind): return next((s for s in self.Sources() if s["kind"] == kind), None)


def wait(f, what, secs=30):
    end = time.time() + secs
    while time.time() < end:
        try:
            r = f()
            if r: return r
        except dbus.DBusException: pass
        time.sleep(0.1)
    raise AssertionError("timed out: " + what)


def error(f):
    try: f()
    except dbus.DBusException as e: return e.get_dbus_name().rsplit(".", 1)[-1]
    return None


class Tests(unittest.TestCase):
    def test_01_library(self):
        wait(lambda: "Movies" in m.titles(), "scan")
        self.assertEqual(m.titles()[:5], ["Movies", "Shows", "Videos", "Music", "Photos"])
        film = m.items("cat:movies")[0]
        self.assertEqual((film["title"], film["year"], film["kind"]), ("Big Test", 2010, "movie"))
        wait(lambda: m.items("cat:movies")[0].get("poster"), "film thumbnail")
        wait(lambda: m.items("cat:music")[0].get("title") == "Waves", "music tags")
        wait(lambda: all(i.get("poster") for i in m.items("cat:photos")), "photo thumbnails")
        wait(lambda: not m.source("local")["scanning"], "scan to finish")
        film = m.items("cat:movies")[0]
        self.assertTrue(abs(film["duration_ms"] - 400_000) < 500)
        self.assertTrue(os.path.getsize(urllib.parse.unquote(film["poster"][7:])) > 500)
        self.assertEqual(m.titles("show:Colour Bars"), ["Season 1", "Season 2"])
        self.assertEqual(m.titles(m.items("cat:music")[0]["id"]), ["Tone 1", "Tone 2"])
        self.assertTrue(m.items("cat:music")[0]["poster"])
        self.assertIn("broken", m.titles("cat:videos"))
        self.assertTrue(m.items("cat:photos")[0]["backdrop"].endswith(".jpg"))
        self.assertEqual(error(lambda: m.Get("f:nope")), "NotFound")

    def test_02_search(self):
        r = m.Search("ete", 10)
        self.assertEqual((r[0]["title"], r[0]["action"]["app"]), ("holiday été", "player"))
        r = m.Search("colour", 10)
        self.assertEqual((len(r), r[0]["action"]["app"]), (1, "media"))
        self.assertEqual(m.Search("", 10), [])
        self.assertEqual(m.Search("%_'\"", 10), [])

    def test_03_playback_and_resume(self):
        eps = m.items("season:1:Colour Bars")
        p = m.Playback(eps[1]["id"], "")
        self.assertTrue(os.path.exists(p["url"]))
        self.assertEqual((len(p["queue"]), p["index"]), (3, 1))  # continues into season 2
        m.ReportProgress(eps[0]["id"], 5_000, 200_000, "stopped")
        self.assertEqual(m.ContinueWatching(10), [])  # barely started
        m.ReportProgress(eps[0]["id"], 100_000, 200_000, "paused")
        self.assertEqual([(i["title"], i["position_ms"]) for i in m.ContinueWatching(10)], [("Episode 1", 100_000)])
        m.ReportProgress(eps[0]["id"], 199_000, 200_000, "stopped")
        c = m.ContinueWatching(10)
        self.assertEqual([(i["id"], i["position_ms"]) for i in c], [(eps[1]["id"], 0)])
        film = m.items("cat:movies")[0]["id"]
        m.ReportProgress(film, 150_000, 400_000, "playing")
        # Killed without warning, as in a power cut.
        m.stop(signal.SIGKILL); m.start()
        self.assertEqual(m.Get(film)["position_ms"], 150_000)
        profiles.active = "p2"; profiles.ActiveChanged("p2")
        wait(lambda: m.ContinueWatching(10) == [], "the other profile's empty list")
        profiles.active = "p1"; profiles.ActiveChanged("p1")
        wait(lambda: len(m.ContinueWatching(10)) == 2, "the first profile's list")
        m.Forget(film)
        self.assertEqual(len(m.ContinueWatching(10)), 1)
        self.assertEqual(error(lambda: m.ReportProgress(film, 1, 1, "dancing")), "InvalidArgument")

    def test_04_photos_queue(self):
        ph = m.items("cat:photos")
        p = m.Playback(ph[0]["id"], "cat:photos")
        self.assertEqual((len(p["queue"]), p["index"]), (2, 0))

    def test_05_usb(self):
        b = "/org/freedesktop/UDisks2/block_devices/sdb1"
        self.assertIsNone(m.source("usb"))
        udisks.present = True; udisks.InterfacesAdded(b, {})
        s = wait(lambda: m.source("usb"), "the USB drive")
        self.assertEqual(s["name"], "HOLIDAY")
        self.assertTrue(udisks.options.startswith("ro,"))
        wait(lambda: "Stick Film" in m.titles("cat:movies"), "the film on the drive")
        film = next(i for i in m.items("cat:movies") if i["title"] == "Stick Film")
        # The settings go on it, which is then read-only again.
        m.SaveSettings(s["id"], '{"a": "é"}')
        self.assertEqual(m.LoadSettings(s["id"]), {"a": "é"})
        self.assertTrue(udisks.mounted and udisks.options.startswith("ro,")); self.assertTrue(m.source("usb")["available"])
        os.remove(USB + "/SmartTV settings.json")
        with self.assertRaises(dbus.DBusException): m.LoadSettings(s["id"])
        # Pulled out without ejecting.
        udisks.present = udisks.mounted = False; udisks.InterfacesRemoved(b, [UD + ".Block"])
        wait(lambda: not m.source("usb"), "the drive to go")
        self.assertNotIn("Stick Film", m.titles("cat:movies"))
        self.assertEqual(error(lambda: m.Playback(film["id"], "")), "Failed")
        udisks.present = True; udisks.InterfacesAdded(b, {})
        wait(lambda: "Stick Film" in m.titles("cat:movies"), "the film again")
        m.Eject(m.source("usb")["id"])
        self.assertFalse(udisks.mounted)
        time.sleep(1)
        self.assertIsNone(m.source("usb"))  # not mounted again while still plugged in

    def test_05b_burst_from_udisks(self):
        """More signals than any queue holds must not stall the service."""
        b = "/org/freedesktop/UDisks2/block_devices/sdb1"
        udisks.present = False; udisks.InterfacesRemoved(b, [UD + ".Block"]); time.sleep(1)     # clears the ejected mark
        udisks.present = True; udisks.InterfacesAdded(b, {})
        wait(lambda: m.source("usb"), "the USB drive")
        for _ in range(500): part.PropertiesChanged(UD + ".Block", {"Size": 1}, [])
        udisks.present = udisks.mounted = False; udisks.InterfacesRemoved(b, [UD + ".Block"])
        wait(lambda: not m.source("usb"), "the drive to go after a burst", 6)

    def test_05c_burst_from_profiles(self):
        for _ in range(500): profiles.ActiveChanged("p1")
        time.sleep(0.5)
        t = time.time(); self.assertTrue(m.Sources()); self.assertLess(time.time() - t, 2)

    def test_06_jellyfin(self):
        a = f"http://127.0.0.1:{jf}/"
        self.assertEqual(error(lambda: m.AddSource(json.dumps({"kind": "jellyfin", "address": a, "user": "ann", "password": "no"}))), "Denied")
        self.assertEqual(error(lambda: m.AddSource(json.dumps({"kind": "jellyfin", "address": "127.0.0.1:9", "user": "a", "password": "b"}))), "Failed")
        l = m.BeginLink("jellyfin", a)
        self.assertEqual(l["code"], "123456")
        Server.quick = True
        s = wait(lambda: m.source("jellyfin"), "Quick Connect")
        self.assertEqual((s["name"], s["available"]), ("Den", True))
        self.assertNotIn("tok-j", json.dumps(m.Sources()))
        root = f"src:{s['id']}"
        lib = m.items(root)[0]
        films = m.items(lib["id"])
        self.assertEqual([f["title"] for f in films], ["Quiet Hill", "Garden Friends"])
        self.assertTrue(films[0]["poster"].startswith("file://"))
        self.assertEqual(films[0]["position_ms"], 90_000)
        self.assertIn("Quiet Hill", [i["title"] for i in m.ContinueWatching(10)])
        self.assertEqual(m.Search("quiet", 5)[0]["title"], "Quiet Hill")
        p = m.Playback(films[0]["id"], "")
        self.assertIn("/Videos/m1/stream?static=true", p["url"])
        self.assertIn("tok-j", p["headers"]["Authorization"])
        self.assertEqual(p["subtitles"][0]["language"], "eng")
        Server.direct = False
        p = m.Playback(films[0]["id"], "")
        self.assertTrue(p["converting"] and p["url"].endswith("master.m3u8?x=1"))
        Server.direct = True
        CALLS.clear()
        for st, t in (("playing", 91_000), ("playing", 95_000), ("stopped", 99_000)):
            m.ReportProgress(films[0]["id"], t, 6_000_000, st); time.sleep(0.3)
        sent = [(c[1], c[3]["PositionTicks"]) for c in CALLS if c[1].startswith("/Sessions")]
        self.assertEqual(sent, [("/Sessions/Playing", 910_000_000), ("/Sessions/Playing/Progress", 950_000_000), ("/Sessions/Playing/Stopped", 990_000_000)])
        # Another profile neither sees nor changes this account's positions.
        profiles.active = "p2"; profiles.ActiveChanged("p2")
        wait(lambda: m.items(lib["id"])[0]["position_ms"] == 0, "own positions")
        CALLS.clear()
        m.ReportProgress(films[0]["id"], 700_000, 6_000_000, "stopped"); time.sleep(0.3)
        self.assertFalse([c for c in CALLS if c[1].startswith("/Sessions")])
        self.assertEqual([i["position_ms"] for i in m.ContinueWatching(10)], [700_000])
        # A child sees only what is rated for children.
        profiles.active = "kid"; profiles.ActiveChanged("kid")
        wait(lambda: [i["title"] for i in m.items(lib["id"])] == ["Garden Friends"], "the rating limit")
        self.assertEqual(error(lambda: m.Playback(films[0]["id"], "")), "Denied")
        self.assertNotIn("Quiet Hill", [i["title"] for i in m.Search("quiet", 5)])
        self.assertNotIn("Movies", m.titles())
        profiles.active = "p1"; profiles.ActiveChanged("p1")
        wait(lambda: len(m.items(lib["id"])) == 2, "the first profile")

    def test_07_plex(self):
        l = m.BeginLink("plex", "")
        self.assertEqual((l["code"], l["url"]), ("WXYZ", "https://plex.tv/link"))
        self.assertIsNone(m.source("plex"))
        Server.pin = True
        s = wait(lambda: m.source("plex"), "plex.tv/link")
        self.assertEqual(s["name"], "Loft")
        lib = m.items(f"src:{s['id']}")[0]
        film = m.items(lib["id"])[0]
        self.assertEqual((film["title"], film["position_ms"]), ("Tall Ship", 300_000))
        p = m.Playback(film["id"], "")
        self.assertTrue(p["url"].endswith("/library/parts/2/hd.mkv"))  # the version this PC can play
        self.assertEqual(p["subtitles"][0]["title"], "Français")
        Server.direct = False
        p = m.Playback(film["id"], "")
        Server.direct = True
        self.assertTrue(p["converting"] and "videoCodec%3Dh264" in p["url"])
        CALLS.clear()
        m.ReportProgress(film["id"], 5_990_000, 6_000_000, "finished"); time.sleep(0.5)
        self.assertTrue({"/:/timeline", "/:/scrobble"} <= {c[1] for c in CALLS})
        # What the Plex app adds.
        root = f"src:{s['id']}"
        rows = m.Rows(root)
        self.assertEqual([r["id"] for r in rows], ["home.continue", "recent"])
        self.assertEqual([i["watched"] for i in rows[1]["items"]], [False, False])  # a show with episodes left
        self.assertEqual(m.items(rows[1]["more"])[0]["id"], film["id"])
        self.assertEqual(len(m.Rows(lib["id"])), 2)
        d = m.Details(film["id"])
        self.assertEqual((d["genres"], d["directors"], d["critics"], d["cast"][0]["title"], d["related"][0]["title"]), (["Drama"], ["D. One"], 8.1, "Ann Actor", "Similar"))
        CALLS.clear()
        m.items(d["cast"][0]["id"]); m.items(lib["id"] + "~added~unwatched")
        asked = [c for c in CALLS if c[1] == "/library/sections/1/all"]
        self.assertIn("actor=12", str(asked[0]) .replace("': '", "=").replace("'", "")); self.assertIn("addedAt:desc", str(asked[1])); self.assertIn("unwatched", str(asked[1]))
        c = m.items(lib["id"].replace(":s.movie.", ":c."))[0]
        self.assertEqual((c["title"], c["children"], m.items(c["id"])[0]["title"]), ("Sea", 2, "Tall Ship"))
        self.assertEqual(m.Playback(film["id"], "")["markers"], [{"kind": "intro", "start_ms": 10000, "end_ms": 40000}])
        self.assertEqual(m.SearchSource(s["id"], "tall", 10)[0]["title"], "Tall Ship")
        CALLS.clear()
        m.SetWatched(film["id"], True); m.SetWatched(film["id"], False)
        self.assertEqual([c[1] for c in CALLS if "scrobble" in c[1]], ["/:/scrobble", "/:/unscrobble"])
        with self.assertRaises(dbus.DBusException): m.items(f"r:{s['id']}:q.//elsewhere/x")

    def test_08_dlna(self):
        if not shutil.which("minidlnad"): self.skipTest("minidlna is not installed")
        os.makedirs(T + "/dlna")
        open(T + "/dlna.conf", "w").write(f"media_dir={MEDIA}\ndb_dir={T}/dlna\nlog_dir={T}/dlna\nport=18200\nfriendly_name=Shelf\nnetwork_interface=lo\n")
        d = subprocess.Popen(["minidlnad", "-S", "-f", T + "/dlna.conf", "-P", T + "/dlna.pid"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.addCleanup(d.kill)
        sid = wait(lambda: m.AddSource(json.dumps({"kind": "dlna", "address": "http://127.0.0.1:18200/rootDesc.xml", "name": "Shelf"})), "minidlna")
        def find(parent, depth=0):
            for i in m.items(parent):
                if i["playable"] and i["kind"] in ("video", "movie"): return i
                if not i["playable"] and depth < 5 and i["title"] != "Music":
                    r = find(i["id"], depth + 1)
                    if r: return r
        v = wait(lambda: find(f"src:{sid}"), "a video on the DLNA server", 20)
        p = m.Playback(v["id"], "")
        out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", p["url"]], capture_output=True, text=True)
        self.assertGreater(float(out.stdout), 1)
        m.RemoveSource(sid)

    def test_09_server_lost_and_restart(self):
        Server.down = True
        m.stop(); m.start()
        wait(lambda: m.source("jellyfin") and not m.source("jellyfin")["available"], "unavailable server")
        self.assertIn("Movies", m.titles())  # the rest still works
        Server.down = False
        m.Scan("")  # also retries connections at once
        wait(lambda: m.source("jellyfin")["available"] and m.source("plex")["available"], "reconnection", 25)

    def test_10_remove(self):
        for k in ("jellyfin", "plex"): m.RemoveSource(m.source(k)["id"])
        self.assertIsNone(m.source("jellyfin"))
        self.assertNotIn("Quiet Hill", [i["title"] for i in m.Recent(50)])
        self.assertEqual(error(lambda: m.RemoveSource("local")), "Denied")
        self.assertEqual(os.stat(T + "/state/media.db").st_mode & 0o777, 0o600)

    def test_11_damaged_database(self):
        m.stop()
        open(T + "/state/media.db", "wb").write(b"rubbish" * 1000)
        m.start()
        wait(lambda: "Movies" in m.titles(), "a new library")


if __name__ == "__main__":
    make_media()
    (d1, a1), (d2, a2) = bus_daemon("session"), bus_daemon("system")
    jf, px = serve(Jellyfin), serve(Plex)
    os.environ.update(DBUS_SESSION_BUS_ADDRESS=a1, DBUS_SYSTEM_BUS_ADDRESS=a2, TVOS_PLEX_TV=f"http://127.0.0.1:{px}", NO_PROXY="*", no_proxy="*")
    dbus.mainloop.glib.threads_init()
    loop = dbus.mainloop.glib.DBusGMainLoop()
    served = dbus.bus.BusConnection(a2, mainloop=loop), dbus.bus.BusConnection(a1, mainloop=loop)
    udisks, profiles = Udisks(served[0]), Profiles(served[1])
    part = Partition(udisks)
    threading.Thread(target=GLib.MainLoop().run, daemon=True).start()
    session = dbus.bus.BusConnection(a1)
    m = Media()
    m.start()
    try:
        ok = unittest.main(exit=False, warnings="ignore").result.wasSuccessful()
    finally:
        m.stop(); d1.kill(); d2.kill(); shutil.rmtree(T, ignore_errors=True)
    sys.exit(not ok)
