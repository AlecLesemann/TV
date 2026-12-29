"""Private TV for tests: a headless sway, the real tvos-mediad and tvos-settingsd, and stand-ins for Apps1 and Power1.
Needs sway, grim, wtype, ffmpeg, python3-dbus and python3-gi."""
import re, atexit, json, os, shutil, subprocess, sys, tempfile, threading, time
import dbus, dbus.service, dbus.mainloop.glib
from gi.repository import GLib

BIN = os.environ.get("TVOS_BIN", "/work/target/release")
QT = os.environ.get("TVOS_QT", "/work/qt/apps")
KEYS = dict(up="Up", down="Down", left="Left", right="Right", ok="Return", back="XF86Back", menu="Menu", playpause="XF86AudioPlay", stop="XF86AudioStop",
            next="XF86AudioNext", prev="XF86AudioPrev", ff="XF86AudioForward", rew="XF86AudioRewind")


def ff(out, *args):
    os.makedirs(os.path.dirname(out), exist_ok=True)
    subprocess.run(["ffmpeg", "-v", "error", "-y", *map(str, args), out], check=True)


def make_media(root):
    """Small files in many formats, all generated."""
    def src(s, size="640x360", rate=24): return ["-f", "lavfi", "-i", f"testsrc2=size={size}:rate={rate}:duration={s}"]
    def tone(s, hz=440): return ["-f", "lavfi", "-i", f"sine=frequency={hz}:duration={s}"]
    fast = ["-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-g", "48", "-c:a", "aac"]
    v = root + "/Videos/"
    os.makedirs(root + "/tmp")
    cues = lambda t: "".join(f"{i + 1}\n00:0{i // 60}:{i % 60:02},000 --> 00:0{i // 60}:{i % 60:02},990\n{t}\n\n" for i in range(290))
    open(root + "/tmp/en.srt", "w").write(cues("English subtitle"))
    open(root + "/tmp/fr.srt", "w").write(cues("Sous-titre français"))
    open(root + "/tmp/ch.txt", "w").write(";FFMETADATA1\n" + "".join(f"[CHAPTER]\nTIMEBASE=1/1\nSTART={a}\nEND={a + 100}\ntitle={t}\n" for a, t in ((0, "Opening"), (100, "Middle"), (200, "Ending"))))
    ff(v + "Test Pattern (2020).mkv", *src(300), *tone(300), *tone(300, 880), "-i", root + "/tmp/en.srt", "-i", root + "/tmp/fr.srt", "-i", root + "/tmp/ch.txt",
       "-map", 0, "-map", 1, "-map", 2, "-map", 3, "-map", 4, "-map_chapters", 5, *fast, "-c:s", "srt",
       "-metadata:s:a:0", "language=eng", "-metadata:s:a:1", "language=fra", "-metadata:s:s:0", "language=eng", "-metadata:s:s:1", "language=fra")
    for e in (1, 2): ff(f"{v}Bars/Season 1/Bars.S01E0{e}.mkv", *src(200, "320x180", 10), *tone(200), *fast)
    f = v + "Formats/"
    ff(f + "hevc10.mkv", *src(8), *tone(8), "-c:v", "libx265", "-preset", "ultrafast", "-x265-params", "log-level=error", "-pix_fmt", "yuv420p10le", "-c:a", "ac3")
    ff(f + "vp9.webm", *src(8), *tone(8), "-c:v", "libvpx-vp9", "-deadline", "realtime", "-cpu-used", 8, "-c:a", "libopus")
    ff(f + "av1.mp4", *src(8, "320x180"), *tone(8), "-c:v", "libsvtav1", "-preset", 12, "-c:a", "aac")
    ff(f + "mpeg2.ts", *src(8), *tone(8), "-c:v", "mpeg2video", "-q:v", 4, "-c:a", "mp2")
    ff(f + "mpeg4.avi", *src(8), *tone(8), "-c:v", "mpeg4", "-c:a", "libmp3lame")
    ff(f + "vc.mov", *src(8), *tone(8), *fast)
    ff(f + "eac3.mkv", *src(8), *tone(8), *fast[:-1], "eac3", "-ac", 6)
    open(f + "damaged.mkv", "wb").write(b"\x1aE\xdf\xa3" + bytes(9000))
    ff(root + "/tmp/art.jpg", "-f", "lavfi", "-i", "gradients=size=600x600:c0=orange:c1=purple:n=2", "-frames:v", 1)
    for n, hz in ((1, 330), (2, 440), (3, 550)):
        ff(f"{root}/Music/Waves/{n}.{'flac' if n == 2 else 'mp3'}", *tone(20 if n > 1 else 6, hz), "-i", root + "/tmp/art.jpg", "-map", 0, "-map", 1, *(["-c:v", "copy"]), "-disposition:v", "attached_pic",
           "-metadata", f"title=Tone {hz}", "-metadata", "artist=The Sines", "-metadata", "album=Waves", "-metadata", f"track={n}")
    for n, size in ((1, "4000x3000"), (2, "1200x2400"), (3, "1920x1080")):
        ff(f"{root}/Photos/Trip/photo {n}.{'png' if n == 3 else 'jpg'}", "-f", "lavfi", "-i", f"testsrc=size={size}", "-frames:v", 1)
    shutil.rmtree(root + "/tmp")


class Apps(dbus.service.Object):
    launched = []
    def __init__(self, bus): super().__init__(dbus.service.BusName("org.tvos.Apps1", bus), "/org/tvos/Apps1")
    @dbus.service.method("org.tvos.Apps1", in_signature="ss")
    def Launch(self, i, o): self.launched.append((str(i), json.loads(o)))
    @dbus.service.signal("org.tvos.Apps1", signature="ss")
    def OptionsReceived(self, i, o): pass
    @dbus.service.signal("org.tvos.Apps1", signature="s")
    def ForegroundChanged(self, i): pass


class Power:
    """Whether the player holds the screensaver off, from its calls to the real power service."""
    def __init__(self, tv): self.tv = tv; self.seen = 0
    def calls(self): return re.findall(r"member=(Inhibit|Release)", self.tv.log("power")[self.seen:])
    def forget(self): self.seen = len(self.tv.log("power"))
    @property
    def held(self): c = self.calls(); return c.count("Inhibit") > c.count("Release")


class Tv:
    def __init__(self, media, mode="1920x1080"):
        self.dir = tempfile.mkdtemp(prefix="tvmedia"); os.chmod(self.dir, 0o700)
        self.out = os.environ.get("OUT", "/tmp/shots"); os.makedirs(self.out, exist_ok=True)
        self.procs = []; atexit.register(self.close)
        a = f"unix:path={self.dir}/bus"
        self.env = dict(os.environ, XDG_RUNTIME_DIR=self.dir, WLR_BACKENDS="headless", WLR_RENDERER="pixman", WLR_LIBINPUT_NO_DEVICES="1", LIBGL_ALWAYS_SOFTWARE="1", QT_QPA_PLATFORM="wayland",
                        QT_FORCE_STDERR_LOGGING="1", DBUS_SESSION_BUS_ADDRESS=a, DBUS_SYSTEM_BUS_ADDRESS=a, TVOS_STATE_DIR=self.dir + "/state", TVOS_MEDIA_DIR=media, TVOS_MPV_OPTIONS="ao=null", TVOS_NO_USB="1")
        self.spawn(["dbus-daemon", "--session", "--nofork", "--address=" + a], "dbus")
        self.wait(lambda: os.path.exists(self.dir + "/bus"), "bus")
        dbus.mainloop.glib.threads_init()
        serving = dbus.bus.BusConnection(a, mainloop=dbus.mainloop.glib.DBusGMainLoop())
        self.apps, self.power = Apps(serving), Power(self)
        self.spawn(["stdbuf", "-oL", "dbus-monitor", "--address", a, "type='method_call',interface='org.tvos.Power1'"], "power")
        GLib.timeout_add(20, lambda: serving.flush() or True)   # signals sent from the test's own thread would wait otherwise
        threading.Thread(target=GLib.MainLoop().run, daemon=True).start()
        self.bus = dbus.bus.BusConnection(a)
        self.spawn([BIN + "/tvos-settingsd"], "settingsd"); self.spawn([BIN + "/tvos-mediad"], "mediad")
        self.wait(lambda: self.bus.name_has_owner("org.tvos.Media1") and self.bus.name_has_owner("org.tvos.Settings1"), "services")
        open(self.dir + "/sway.conf", "w").write(f"output * mode {mode}\noutput * bg #202020 solid_color\ndefault_border none\nxwayland disable\nfor_window [app_id=\"tvos-.*\"] fullscreen enable\n")
        self.spawn(["sway", "-c", self.dir + "/sway.conf"], "sway")
        disp = lambda: [n for n in os.listdir(self.dir) if n.startswith("wayland-") and not n.endswith("lock")]
        self.wait(disp, "sway")
        self.env["WAYLAND_DISPLAY"] = disp()[0]
        self.spawn(["wtype", "-s", "3600000"], "wtype")  # keeps a keyboard on the seat

    def spawn(self, cmd, log):
        p = subprocess.Popen(cmd, env=self.env, stdout=open(f"{self.dir}/{log}.log", "a"), stderr=subprocess.STDOUT); self.procs.append(p); return p
    def log(self, n): return open(f"{self.dir}/{n}.log").read()
    def wait(self, f, what, secs=20):
        end = time.time() + secs
        while time.time() < end:
            try:
                r = f()
                if r: return r
            except (dbus.DBusException, IndexError): pass
            time.sleep(0.05)
        if "WAYLAND_DISPLAY" in self.env: self.shot("failed", 0)
        raise AssertionError("timed out: " + what)
    def media(self, m, *a):
        sig = {"Browse": "suu", "ContinueWatching": "u", "Recent": "u", "Search": "su", "ReportProgress": "sxxs"}.get(m, "s" * len(a))
        r = dbus.Interface(self.bus.get_object("org.tvos.Media1", "/org/tvos/Media1", introspect=False), "org.tvos.Media1").get_dbus_method(m)(*a, signature=sig)
        return json.loads(r) if r else r
    def items(self, parent): return self.media("Browse", parent, 0, 500)["items"]
    def get(self, k): return dbus.Interface(self.bus.get_object("org.tvos.Settings1", "/org/tvos/Settings1", introspect=False), "org.tvos.Settings1").Get(k, signature="s")
    def set(self, k, v): dbus.Interface(self.bus.get_object("org.tvos.Settings1", "/org/tvos/Settings1", introspect=False), "org.tvos.Settings1").Set(k, json.dumps(v), signature="ss")
    def start(self, app, options): self.app = self.spawn([f"{QT}/{app}/tvos-{app}", "--options", json.dumps(options)], app); return self.app
    def keys(self, names, pause=0.15):
        for n in names.split(): subprocess.run(["wtype", "-k", KEYS.get(n, n)], env=self.env, check=True); time.sleep(pause)
    def hold(self, key, ms): subprocess.run(["wtype", "-P", KEYS[key], "-s", str(ms), "-p", KEYS[key]], env=self.env, check=True)
    def shot(self, name, settle=0.6):
        time.sleep(settle); p = f"{self.out}/{name}.png"; subprocess.run(["grim", p], env=self.env, check=True); return p
    def close(self):
        for p in reversed(self.procs):
            if p.poll() is None: p.terminate()
        for p in self.procs:
            try: p.wait(5)
            except subprocess.TimeoutExpired: p.kill()
        shutil.rmtree(self.dir, ignore_errors=True)
