"""Drives the settings app with key presses in a headless sway, against the real settingsd.
NetworkManager, BlueZ, logind, appd, updated, inputd and the shell are mocks (python3-dbusmock).
Usage: run.py SETTINGS_APP SETTINGSD OUT_DIR [shots | flows | look]"""
import http.server, json, os, subprocess, sys, tempfile, threading, time
import dbus

APP, DAEMON, OUT = sys.argv[1:4]; PART = sys.argv[4] if len(sys.argv) > 4 else ""
os.makedirs(OUT, exist_ok=True)
T = tempfile.mkdtemp(); os.chmod(T, 0o700); os.makedirs(T + "/state")
MODE, SCALE = os.environ.get("MODE", "1920x1080"), os.environ.get("SCALE", "1")
os.environ.update(XDG_RUNTIME_DIR=T, TVOS_STATE_DIR=T + "/state", HOME=T, WLR_BACKENDS="headless", WLR_RENDERER="pixman", WLR_LIBINPUT_NO_DEVICES="1",
                  LIBGL_ALWAYS_SOFTWARE="1", QT_QPA_PLATFORM="wayland", QT_FORCE_STDERR_LOGGING="1")
fails, procs = [], []
def check(name, got, want=True):
    print(("ok   " if got == want else "FAIL ") + name + ("" if got == want else f": got {got!r}, want {want!r}"), flush=True)
    if got != want: fails.append(name)
def wait(f, t=6):
    end = time.time() + t
    while True:
        try:
            if r := f(): return r
        except (dbus.DBusException, IndexError, KeyError): pass
        if time.time() > end: return None
        time.sleep(.05)
def run(*a, log):
    p = subprocess.Popen(a, stdout=open(f"{T}/{log}.log", "a"), stderr=subprocess.STDOUT); procs.append(p); return p
def log(n): return open(f"{T}/{n}.log").read()
for kind in ("SESSION", "SYSTEM"):
    out = subprocess.run(["dbus-daemon", "--session", "--fork", "--print-address=1", "--print-pid=1"], capture_output=True, text=True).stdout.split()
    procs.append(int(out[1])); os.environ[f"DBUS_{kind}_BUS_ADDRESS"] = out[0]
SES, SYS = dbus.SessionBus(), dbus.SystemBus()
def api(n, bus=None): return dbus.Interface((bus or SES).get_object("org.tvos." + n, "/org/tvos/" + n), "org.tvos." + n)
def mock(bus, name, methods, props=None):
    run("python3", "-m", "dbusmock", "--session" if bus is SES else "--system", "org.tvos." + name, "/org/tvos/" + name, "org.tvos." + name, log=name)
    m = wait(lambda: dbus.Interface(bus.get_object("org.tvos." + name, "/org/tvos/" + name), "org.freedesktop.DBus.Mock"))
    m.AddMethods("org.tvos." + name, dbus.Array([(n, i, o, c) for n, i, o, c in methods], signature="(ssss)"))
    if props: m.AddProperties("org.tvos." + name, dbus.Dictionary(props, signature="sv"))
    return m

APPS = [dict(id="youtube", name="YouTube", kind="web", installed=True, state="stopped", description="Videos, music and live streams", update_available=True),
        dict(id="netflix", name="Netflix", kind="web", installed=True, state="running", description="Films and series", subscription=True, limitations=["Plays in up to 1080p on this computer."]),
        dict(id="settings", name="Settings", kind="native", installed=True, state="running", hidden=True, removable=False),
        dict(id="crave", name="Crave", kind="web", installed=False, state="stopped", description="Canadian and HBO series", subscription=True)]
DEVICES = [dict(id="1915:1025:XING WEI 2.4G USB", name="XING WEI 2.4G USB", kind="keyboard", bus="usb", mapping={}), dict(id="045e:028e:Xbox", name="Xbox 360 Controller", kind="gamepad", bus="usb", mapping={"310": "volume_down"})]
def keys(names, pause=.09):
    M = dict(up="Up", down="Down", left="Left", right="Right", ok="Return", back="XF86Back", esc="Escape")
    for n in names.split():
        n, _, times = n.partition("*")
        for _ in range(int(times or 1)): subprocess.run(["wtype", "-k", M.get(n, n)], check=True); time.sleep(pause)
def text(s): subprocess.run(["wtype", s], check=True); time.sleep(.2)
def shot(n, settle=.7): time.sleep(settle); subprocess.run(["grim", f"{OUT}/{n}.png"], check=True)
def warnings(): return [l for l in log("app").splitlines() if l.strip() and "propagateSizeHints" not in l and "MESA" not in l and "libEGL" not in l]
app = None
def start(page=None, *more):
    global app
    if app: app.kill(); app.wait()
    app = run(APP, *(["--options", json.dumps({"page": page})] if page else []), *more, log="app"); time.sleep(1.6)

try:
    for t in ("bluez5", "logind", "networkmanager"): run("python3", "-m", "dbusmock", "--system", "--template", t, log=t)
    apps = mock(SES, "Apps1", [("List", "", "s", "ret = %r" % json.dumps(APPS)), ("Get", "s", "s", "import json; ret = json.dumps([a for a in json.loads(%r) if a['id'] == args[0]][0])" % json.dumps(APPS)),
                               *[(n, "s", "", "") for n in ("Install", "Uninstall", "Update", "Close")], ("Launch", "ss", "", "")])
    mock(SES, "Shell1", [("Toast", "ss", "", ""), ("ShowOverlay", "s", "", "")])
    inp = mock(SYS, "Input1", [("ListDevices", "", "s", "ret = %r" % json.dumps(DEVICES)), ("Learn", "s", "", ""), ("SetMapping", "ss", "", ""), ("Configure", "s", "", ""), ("TvPower", "b", "", "")], {"CecAvailable": False, "Keymap": "native"})
    mock(SYS, "Update1", [("Status", "", "s", "ret = %r" % json.dumps(dict(current="0.1.0", available="0.2.0", state="idle", percent=0, error=""))), ("Check", "", "", ""), ("Apply", "", "", "")])
    nm = wait(lambda: dbus.Interface(SYS.get_object("org.freedesktop.NetworkManager", "/org/freedesktop/NetworkManager"), "org.freedesktop.DBus.Mock"))
    wifi = nm.AddWiFiDevice("mock_WiFi1", "wlan0", 30)
    for i, (n, s, sec) in enumerate([("Home WiFi", 88, 0x100), ("Neighbours", 45, 0x100), ("Cafe Open", 30, 0)]): nm.AddAccessPoint(wifi, f"AP{i}", n, f"00:23:F8:7E:12:B{i}", 2, 2425, 5400, s, sec)
    bz = dbus.Interface(SYS.get_object("org.bluez", "/"), "org.bluez.Mock"); bz.AddAdapter("hci0", "tv"); bz.AddDevice("hci0", "11:22:33:44:55:66", "Couch Remote"); bz.AddDevice("hci0", "11:22:33:44:55:77", "Kitchen speaker"); bz.PairDevice("hci0", "11:22:33:44:55:77")
    open(T + "/sway.conf", "w").write(f"output * mode {MODE} scale {SCALE}\noutput * bg #000000 solid_color\ndefault_border none\nxwayland disable\n")
    run("sway", "-c", T + "/sway.conf", log="sway"); os.environ["WAYLAND_DISPLAY"] = wait(lambda: [f for f in os.listdir(T) if f.startswith("wayland-") and "lock" not in f][0])
    run("wtype", "-s", "3600000", log="wtype")
    run(DAEMON, log="settingsd"); wait(lambda: SES.name_has_owner("org.tvos.System1")); S, P = api("Settings1"), api("Profiles1")
    get = lambda k: json.loads(S.Get(k)); people = lambda: json.loads(P.List())

    if PART in ("", "look"):
        start("look"); shot("look"); keys("right ok"); check("design chosen", bool(wait(lambda: get("look.design") == "midnight"))); shot("look-midnight")
        keys("down right ok"); check("design of the next row", bool(wait(lambda: get("look.design") == "retro"))); S.Reset("look.design")
        keys("down*3 right ok"); check("layout chosen", bool(wait(lambda: get("look.layout") != "featured"))); shot("look-layouts"); keys("down*5"); shot("look-end")
        start("look"); keys("down*6 ok"); shot("home-options"); keys("down ok"); check("surprise button off", bool(wait(lambda: get("home.surprise") is False))); keys("down ok"); check("greeting on", bool(wait(lambda: get("home.greeting") is True)))
        keys("down*5 ok"); check("row hidden", bool(wait(lambda: list(get("home.hidden_rows") or []) == ["watching"]))); shot("home-rows")
        for k in ("home.surprise", "home.greeting", "home.hidden_rows"): S.Reset(k)
        start("look"); keys("down*7 ok"); shot("backgrounds"); keys("down*3 right ok"); check("scene chosen", bool(wait(lambda: get("background.kind") == "scene" and get("background.scene") == "dunes"))); keys("down"); shot("scenes")
        keys("down*4 ok"); shot("blends"); check("blend chosen", bool(wait(lambda: get("background.kind") == "blend"))); keys("down*2 ok"); shot("colours"); check("colour chosen", bool(wait(lambda: get("background.kind") == "color")))
        start("power"); keys("down*5 ok"); time.sleep(1); shot("savers"); keys("ok"); check("try it now", bool(wait(lambda: "screensaver" in log("Shell1")))); keys("down*2 ok"); check("screensaver chosen", bool(wait(lambda: get("screensaver.style") == "lights"))); keys("down*3"); shot("savers-2"); keys("down*3"); shot("savers-3"); S.Reset("screensaver.style")
        for k in json.loads(S.GetAll("")):
            if k.startswith(("look.", "background.")): S.Reset(k)
    if PART in ("", "system"):
        import http.server, threading
        class Big(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200); self.end_headers()
                try:
                    for _ in range(400): self.wfile.write(b"x" * 65536); time.sleep(.02)
                except OSError: pass
            def log_message(self, *a): pass
        web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Big); threading.Thread(target=web.serve_forever, daemon=True).start()
        mock(SES, "Media1", [("Sources", "", "s", "ret = %r" % json.dumps([dict(id="usb-1", kind="usb", name="HOLIDAY", available=True)])), ("SaveSettings", "ss", "", "open('%s/saved', 'w').write(args[1])" % T), ("LoadSettings", "s", "s", "ret = open('%s/saved').read()" % T)])
        S.Set("look.design", '"forest"'); start("about"); keys("down*7 ok"); check("settings saved", bool(wait(lambda: os.path.exists(T + "/saved")))); saved = json.load(open(T + "/saved"))["settings"]
        check("what is in them", (saved.get("look.design"), "system.setup_complete" in saved), ("forest", False)); shot("about")
        S.Reset("look.design"); keys("down ok"); time.sleep(.6); keys("down ok"); check("settings restored", bool(wait(lambda: get("look.design") == "forest"))); S.Reset("look.design")
        start("network", f"--speed-url=http://127.0.0.1:{web.server_port}/"); keys("down*9 ok"); time.sleep(3); shot("speed-running"); time.sleep(6.5); shot("speed"); web.shutdown()
    if PART in ("", "shots"):
        start()
        for i, n in enumerate("network bluetooth picture look sound remote phone apps storage profiles parental accessibility subtitles power time update about".split()):
            shot(f"{i:02}-{n}"); keys("down")
        for page in ("bluetooth", "sound", "remote", "about"): start(page); shot(f"in-{page}")
        S.Set("accessibility.high_contrast", "true"); S.Set("accessibility.text_scale", "1.5"); start("accessibility"); shot("contrast-large"); start("parental"); shot("contrast-parental")
        S.Reset("accessibility.high_contrast"); S.Reset("accessibility.text_scale")

    if PART in ("", "flows"):
        # Every row of every page can be reached and left again.
        start(); keys("down*20 up*20"); check("still running after walking the menu", app.poll(), None)
        start("sound"); before = get("audio.volume"); keys("right*2"); check("volume slider", bool(wait(lambda: get("audio.volume") == before + 10)))
        keys("down*3 ok"); check("surround toggle", bool(wait(lambda: get("audio.surround"))))
        keys("ok left"); keys("down ok down*2 ok"); time.sleep(.3)
        check("left returns to the menu, OK enters the next page", bool(wait(lambda: "Learn" not in log("Input1"))))
        start("remote"); keys("ok"); shot("teach-choose"); keys("down*2 ok"); shot("teach-wait"); check("learning", bool(wait(lambda: "Learn" in log("Input1"))))
        inp.EmitSignal("org.tvos.Input1", "Learned", "su", ["1915:1025:XING WEI 2.4G USB", dbus.UInt32(353)])
        check("button taught", bool(wait(lambda: 'SetMapping "1915:1025:XING WEI 2.4G USB" "{\\"353\\":\\"home\\"}"' in log("Input1") or '{"353":"home"}' in log("Input1").replace("\\", "")))); shot("taught")
        start("network"); keys("down*2 ok"); shot("wifi-password"); text("correct horse"); keys("Tab"); check("joining Wi-Fi", bool(wait(lambda: "correct horse" in log("networkmanager"), 8))); time.sleep(.5); shot("wifi-joined")
        start("apps"); keys("ok"); check("update all", bool(wait(lambda: 'Update ""' in log("Apps1")))); keys("down ok"); shot("app-detail"); keys("down*2 ok down*0"); shot("app-remove"); keys("ok"); check("remove asks and removes", bool(wait(lambda: "Uninstall" in log("Apps1"))))
        keys("back"); shot("apps-again"); start("time"); keys("ok"); keys("BackSpace*20"); text("Den TV"); keys("Tab"); check("name typed on a keyboard", bool(wait(lambda: get("system.name") == "Den TV")))
        keys("down ok"); shot("zone-region"); keys("down*30 up*30 down ok"); time.sleep(.3); shot("zone-city"); keys("down ok"); check("time zone chosen", bool(wait(lambda: get("system.timezone") != "America/Vancouver"))); print("     ", get("system.timezone"))
        # Profiles: add one, make it a kids profile, set the grown-up's PIN, then try to get in as the child.
        start("profiles"); keys("down ok"); text("Robin"); keys("Tab"); check("profile added", bool(wait(lambda: len(people()) == 2))); time.sleep(.8); shot("profile-editor")
        keys("down*4 ok"); check("kids switch", bool(wait(lambda: [p for p in people() if p.get("kids")]))); shot("profile-kids")
        keys("back"); time.sleep(.4); keys("up*3 ok"); time.sleep(.4); keys("down*3 ok"); time.sleep(.3); text("1234"); time.sleep(.5); shot("pin-again"); text("1234")
        check("PIN set", bool(wait(lambda: [p for p in people() if p["has_pin"]], 4)))
        kid = [p for p in people() if p.get("kids")][0]["id"]; P.Activate(kid, ""); start(); shot("gate"); text("0000"); time.sleep(.8); shot("gate-wrong"); check("child is kept out", app.poll(), None)
        text("1234"); time.sleep(1); shot("gate-open"); keys("down"); start(); keys("back"); time.sleep(.6); check("Back at the PIN leaves settings", app.poll(), 0)
        P.Activate("default", "1234"); start("power"); keys("down ok down*2 ok"); check("sleep after", bool(wait(lambda: get("power.sleep_after_minutes") == 30)))
        class Towns(http.server.BaseHTTPRequestHandler):       # stands in for Open-Meteo
            def log_message(self, *a): pass
            def do_GET(self): self.send_response(200); self.end_headers(); self.wfile.write(json.dumps(dict(results=[dict(name="Trail", admin1="British Columbia", country="Canada", latitude=49.1, longitude=-117.7)]) if "name=Trail" in self.path else {}).encode())
        towns = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Towns); threading.Thread(target=towns.serve_forever, daemon=True).start()
        start("power", f"--weather-api=http://127.0.0.1:{towns.server_port}"); keys("down*6 ok"); time.sleep(.3); text("Xy"); keys("Tab"); time.sleep(.6); shot("no-town"); check("no town, no weather", get("weather.place"), [])
        keys("ok"); time.sleep(.3); keys("ok"); time.sleep(.3); text("Trail"); keys("Tab"); time.sleep(.6); shot("towns"); keys("ok"); check("town chosen", bool(wait(lambda: get("weather.place") == ["Trail", 49.1, -117.7]))); shot("weather")
        keys("up*4 ok"); time.sleep(.3); keys("down*7 ok"); check("sleep after the video", bool(wait(lambda: int(dbus.Interface(api("Power1").proxy_object, "org.freedesktop.DBus.Properties").Get("org.tvos.Power1", "SleepTimer")) == -1))); shot("after-video"); api("Power1").SetSleepTimer(0)
        start("storage"); time.sleep(.5); keys("ok"); check("cache cleared", bool(wait(lambda: "freed" in log("Shell1")))); start("about"); keys("down*10 ok"); time.sleep(.3); shot("reset-pin"); text("1234"); time.sleep(.6); shot("reset-ask"); keys("ok"); time.sleep(.3)
        check("reset starts on Cancel", os.path.exists(T + "/state/.factory-reset"), False); keys("back back"); time.sleep(.6); check("Back leaves the app", app.poll(), 0)
    w = warnings(); check("no warnings", w[:12], [])
    print("     ", [l for l in open(f"/proc/{app.pid}/status") if "RSS" in l] if app.poll() is None else "")
finally:
    for p in reversed(procs):
        try: os.kill(p if isinstance(p, int) else p.pid, 9)
        except OSError: pass
    if fails: print("--- settingsd\n" + log("settingsd")[-800:])
print("FAILED: " + ", ".join(fails) if fails else "ALL PASSED"); sys.exit(bool(fails))
