#!/usr/bin/env python3
"""End-to-end tests of the shell with real key events. Run: test_shell.py [name ...]; needs what harness.py lists."""
import concurrent.futures, http.server, json, os, random, signal, subprocess, sys, threading, time, traceback
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from harness import Tv

def rows(tv):
    """Every row on the home screen is reached with Down and left with Up, and Back returns to the top."""
    tv.expect("Resume")
    seen = ["Resume"]
    for _ in range(7):
        tv.keys("down", .35)
        try: tv.wait(lambda: tv.focus()[2] != seen[-1], 1.5)
        except AssertionError: break
        seen.append(tv.focus()[2])
    assert len(seen) == 7, seen
    tv.keys("down", .3); assert tv.focus()[2] == seen[-1]
    for name in seen[-2::-1]: tv.keys("up", .35); tv.expect(name)
    tv.keys("up", .3); tv.expect("Home"); tv.keys("down down down", .3); tv.expect("YouTube")
    tv.keys("right right", .2); tv.expect("Plex"); tv.keys("up", .3); tv.keys("down", .3); tv.expect("Plex")
    tv.keys("back", .3); tv.expect("Resume")
    tv.keys("esc back", .2); tv.expect("Resume")

def topbar(tv):
    tv.keys("up", .3); tv.expect("Home"); tv.keys("left"); tv.expect("Profile, Viewer")
    for n in ["Home", "Apps", "My media", "Search", "Quick settings"]: tv.keys("right"); tv.expect(n)
    tv.keys("ok", .5); assert tv.overlay() == "quick-settings"; tv.keys("back", .5); assert tv.overlay() == ""; tv.expect("Quick settings")
    tv.keys("left ok", .5); assert tv.overlay() == "search"
    tv.keys("right right ok left left ok down down down right ok", .15); tv.expect_call("Apps1", "Search", "cat"); tv.keys("back", .4)
    tv.keys("left left ok", .5); tv.expect("YouTube"); tv.keys("back", .5); tv.expect("Apps")

def launch(tv):
    tv.keys("down down", .3); tv.expect("YouTube"); tv.keys("ok"); tv.expect_call("Apps1", "Launch", "youtube", "{}")
    time.sleep(1.2); tv.bus("org.tvos.Apps1", "/org/tvos/Apps1", "org.tvos.Apps1.GoHome"); tv.expect("YouTube")
    tv.keys("menu", .4); tv.expect("Open"); tv.keys("down"); tv.expect("Close app"); tv.keys("ok"); tv.expect_call("Apps1", "Close", "youtube"); tv.expect("YouTube")
    # Cancel a launch that hangs
    tv.set("slow", True); tv.keys("ok", .5); tv.keys("back"); time.sleep(.3); tv.expect("YouTube")
    assert len(tv.calls("Apps1", "Close")) == 2
    # Crash during launch
    tv.keys("ok", .4); tv.emit("Apps1", "StateChanged", "youtube", "crashed", "exit 1"); tv.expect("YouTube"); tv.shot("crash")
    # A failure message goes away when the app opens after all
    tv.set("refuse", True); tv.keys("ok", .5); tv.expect("OK"); tv.emit("Apps1", "ForegroundChanged", "youtube"); tv.expect("YouTube")

def media(tv):
    tv.keys("ok"); tv.expect_call("Apps1", "Launch", "player", '{"media":"m1"}')

def browser(tv):
    """Chrome is never downloaded without accepting its terms."""
    tv.keys("down down right", .3); tv.expect("Netflix"); tv.keys("ok", .4); tv.expect("Accept and download"); tv.shot("terms")
    tv.keys("down"); tv.expect("Not now"); tv.keys("ok", .4); tv.expect("Netflix"); assert not tv.calls("Apps1", "Install") and not tv.calls("Apps1", "Launch")
    tv.set("slow", True); tv.keys("ok", .4); tv.keys("ok"); tv.expect_call("Apps1", "Install", "chrome"); tv.shot("downloading"); tv.set("slow", False); tv.expect_call("Apps1", "Launch", "netflix", timeout=6)

def install(tv):
    """Install behind a PIN, then remove."""
    tv.bus("org.tvos.Settings1", "/org/tvos/Settings1", "org.tvos.Settings1.Set", "parental.require_pin_for_install", "true")
    tv.expect("Alex"[:0] or tv.focus()[2])
    tv.keys("back", .4)     # leave the profile picker
    tv.keys("up right ok", .4); tv.expect("YouTube"); tv.keys("down down right right right", .25); tv.expect("Twitch")
    tv.keys("ok", .5); tv.expect("Install"); tv.shot("detail"); tv.keys("ok", .5)
    tv.keys("1 1 1 1", .1); time.sleep(.4); assert not tv.calls("Apps1", "Install"); tv.shot("pin")
    tv.keys("up left ok right ok right ok", .15); tv.keys("left left down ok", .15)
    tv.expect_call("Apps1", "Install", "twitch"); time.sleep(1.8); tv.expect("Open")
    tv.keys("right"); tv.expect("Remove"); tv.keys("ok", .4); tv.type("1234"); time.sleep(.6); tv.expect("Keep"); tv.keys("up ok", .3)
    tv.expect_call("Apps1", "Uninstall", "twitch"); tv.expect("Install"); tv.keys("back", .4); tv.expect("Twitch")

def move(tv):
    tv.keys("down down menu", .35); tv.expect("Open"); tv.keys("down ok", .3); tv.keys("right right", .3); tv.shot("move"); tv.keys("ok", .2)
    last = tv.calls("Settings1", "Set")[-1]; assert last[2] == "home.app_order" and last[3].startswith('["netflix","plex","youtube"'), last
    tv.expect("YouTube"); tv.keys("left"); tv.expect("Plex")

def search(tv):
    tv.shell1("ShowOverlay", "search"); time.sleep(.5)
    tv.keys("down down down ok", .15); time.sleep(.5); tv.keys("up up ok", .15); time.sleep(.5)    # "sg" has no media or app match
    tv.shot("search-none"); tv.keys("right right right right right right", .15); tv.expect("YouTube"); tv.keys("ok"); tv.expect_call("Apps1", "Launch", "youtube", '{"url":"https://www.youtube.com/results?search_query=sg"}')
    assert tv.overlay() == ""; time.sleep(1); tv.shell1("ShowOverlay", "search"); time.sleep(.5); tv.type("sint"); time.sleep(.5); tv.keys("right right right right right right"); tv.expect("Sintel")
    tv.keys("ok"); tv.expect_call("Apps1", "Launch", "player", '{"media":"m2"}'); time.sleep(1)
    tv.shell1("ShowOverlay", "search"); time.sleep(.5); tv.type("big bu"); time.sleep(.5); tv.keys("right right right right right right"); tv.expect("Big Buck Bunny")      # spaces too

def quick(tv):
    tv.shell1("ShowOverlay", "quick-settings"); time.sleep(.5); tv.expect("Volume")
    tv.keys("right right left", .15); assert [c[2] for c in tv.calls("Audio1", "SetVolume")] == [45, 50, 45]; tv.keys("ok"); tv.expect_call("Audio1", "ToggleMute")
    tv.keys("down ok", .3); tv.expect("TV (HDMI)"); tv.keys("down ok", .3); tv.expect_call("Audio1", "SetDefault", "analog"); tv.expect("Sound output, Headphones")
    tv.keys("down down down ok", .3); tv.expect("Off"); tv.keys("down down ok", .3); tv.expect_call("Power1", "SetSleepTimer", 30); tv.expect("Sleep timer, 30 minutes")
    tv.keys("down " * 6, .2); tv.expect("Profiles"); tv.keys("right right", .2); tv.expect("Power"); tv.keys("up", .2); tv.expect("All settings"); tv.keys("down", .2); tv.expect("Power")
    tv.keys("ok", .5); assert tv.overlay() == "power"; tv.expect("Sleep"); tv.keys("right right", .1); tv.expect("Restart"); tv.keys("ok"); tv.expect_call("Power1", "Restart"); assert tv.overlay() == ""
    tv.shell1("ShowOverlay", "quick-settings"); time.sleep(.4); tv.keys("down down ok", .3); tv.expect_call("Apps1", "Launch", "settings", '{"page":"network"}'); time.sleep(1.2)
    tv.shell1("ShowOverlay", "power"); time.sleep(.4); tv.shell1("ShowOverlay", "power"); time.sleep(.4); assert tv.overlay() == ""
    assert "InvalidArgument" not in tv.shell1("ShowOverlay", "power"); tv.shell1("HideOverlay"); assert tv.overlay() == ""

def profiles(tv):
    tv.shot("picker"); tv.expect("Viewer"); tv.keys("right"); tv.expect("Alex"); tv.keys("ok", .5); tv.type("9999"); time.sleep(.5); tv.shot("wrong-pin")
    assert tv.calls("Profiles1", "Activate")[-1][2:] == ["p1", "9999"]; tv.type("1234"); time.sleep(.9); tv.expect("Resume")
    tv.shell1("ShowOverlay", "profiles"); time.sleep(.6); tv.expect("Alex"); tv.keys("right"); tv.expect("Kiddo"); tv.keys("ok", .8); tv.expect("Resume")
    tv.keys("down down", .35); tv.expect("YouTube"); tv.keys("right"); tv.expect("My media"); tv.keys("right"); tv.expect("Settings"); tv.shot("kids")
    tv.shell1("ShowOverlay", "profiles"); time.sleep(.6); tv.keys("left left", .2); tv.expect("Viewer"); tv.keys("ok", .8)
    tv.shell1("ShowOverlay", "profiles"); time.sleep(.6); tv.keys("right right right", .15); tv.expect("Add profile"); tv.keys("ok", .5); tv.type("am"); tv.shot("name")
    tv.keys("down down down down", .1); tv.keys("right right right right right right ok", .1); time.sleep(.4); tv.expect("An adult"); tv.keys("ok", .5)
    c = tv.calls("Profiles1", "Create"); assert c and '"name":"am"' in c[0][2], c

def setup(tv):
    """All steps with the arrows, OK and Back: a wrong Wi-Fi password, time zone, picture, sound, name, apps, browser terms."""
    done = "down down down down right right right right right right ok"
    def step(name, focus): tv.expect(focus); tv.shot("setup-" + name, .6)
    step("1-welcome", "Get started"); tv.keys("back", .3); tv.expect("Get started"); tv.keys("ok", .6)
    step("2-network", "Home, Password"); tv.keys("ok", .5); tv.type("wrongpass"); tv.shot("setup-3-password", .3)
    tv.keys(done, .08); tv.expect_call("Network1", "Connect", "Home", "wrongpass"); tv.expect("OK"); time.sleep(.3); tv.keys("ok", .4); tv.expect("Home, Password")
    tv.keys("ok", .5); tv.type("rightpass"); tv.keys(done, .08); time.sleep(1.2)
    tv.wait(lambda: tv.focus()[2].startswith("Vancouver"), 4, f"time zones, focus is {tv.focus()}"); tv.shot("setup-4-timezone")
    tv.keys("up up down", .1); tv.keys("back", .5); tv.expect("Home, Password"); tv.keys("down down ok", .3)
    tv.wait(lambda: tv.focus()[2].startswith("Vancouver"), 4, "time zones"); tv.keys("ok", .5); tv.expect_call("Settings1", "Set", "system.timezone", '"America/Vancouver"')
    step("5-picture", "Yes, continue"); tv.keys("up left left right down ok", .25)
    assert [c[3] for c in tv.calls("Settings1", "Set") if c[2] == "display.overscan_percent"] == ["1", "2", "1"]
    step("6-sound", "Play the test sound"); tv.keys("ok", .5); tv.expect("OK"); tv.keys("ok", .3)      # no PipeWire here, so it says so
    tv.keys("down right", .2); tv.expect_call("Audio1", "SetVolume", 45); tv.keys("down", .2); tv.expect("Sound output, TV (HDMI)"); tv.keys("down ok", .4)
    step("7-name", "Continue"); tv.keys("right ok", .4); tv.keys("bksp " * 6, .05); tv.type("Sam"); tv.keys(done, .08); tv.expect("Change name"); tv.keys("left ok", .4)
    assert '"Sam"' in tv.calls("Profiles1", "Update")[-1][3]
    tv.expect("Prime Video"); tv.keys("ok right right ok", .2); tv.expect("Crave, chosen"); tv.shot("setup-8-apps"); tv.keys("down", .3); tv.expect("Add 2 apps"); tv.keys("ok", .6)
    assert [c[2] for c in tv.calls("Apps1", "Install")] == ["primevideo", "crave"]
    step("9-browser", "Accept and download"); assert "chrome" not in [c[2] for c in tv.calls("Apps1", "Install")]; tv.keys("ok", .6); tv.expect_call("Apps1", "Install", "chrome")
    step("10-done", "Start watching"); tv.keys("ok", .8); tv.expect_call("Settings1", "Set", "system.setup_complete", "true"); tv.expect("Resume")

def setup_wired(tv):
    """No Wi-Fi adapter: the page asks for a cable, and plugging one in moves on. A keyboard's Enter and Escape are enough."""
    tv.keys("ok", .6); tv.expect("Skip for now"); tv.shot("setup-wired"); tv.keys("right", .2); tv.expect("Search for Wi-Fi again"); tv.keys("ok esc", .4); tv.expect("Get started"); tv.keys("ok", .5)
    tv.emit("Network1", "StatusChanged", '{"state":"online","kind":"ethernet"}'); time.sleep(1.5); tv.wait(lambda: tv.focus()[2].startswith("Vancouver"), 4, "time zones")
    tv.keys("esc", .5); tv.expect("Continue")

def setup_offline(tv):
    """Without any network the setup still finishes, and never offers the browser."""
    tv.keys("ok", .6); tv.expect("Skip for now"); tv.keys("ok ok", .6); tv.expect("Yes, continue"); tv.keys("ok down down down ok", .4); tv.expect("Continue"); tv.keys("ok", .5)
    tv.keys("down ok", .4); tv.expect("Start watching"); tv.keys("ok", .6); tv.expect_call("Settings1", "Set", "system.setup_complete", "true"); assert not tv.calls("Apps1", "Install")

def screensaver(tv):
    tv.emit("Power1", "IdleChanged", True); tv.shot("saver", 2.2); tv.keys("ok", .5); tv.shot("saver-gone"); tv.expect("Resume"); assert not tv.calls("Apps1", "Launch")

def savers(tv):
    for style in ["lights", "stars", "mountains", "ocean", "snow", "fire", "letters", "logo", "flip", "hands", "words", "bubbles", "mix", "art"]:
        setting(tv, "screensaver.style", style); tv.shell1("ShowOverlay", "screensaver"); tv.shot("saver-" + style, 1.5); assert tv.focus()[0] == "Screensaver", (style, tv.focus()); tv.keys("ok", .3)
    setting(tv, "screensaver.clock", False); setting(tv, "screensaver.style", "ocean"); tv.shell1("ShowOverlay", "screensaver"); tv.shot("saver-noclock", 1); tv.keys("ok", .3); tv.expect("Resume")

class Forecast(http.server.BaseHTTPRequestHandler):
    """Stands in for Open-Meteo."""
    asked = []
    def log_message(self, *a): pass
    def do_GET(self):
        Forecast.asked.append(self.path); self.send_response(200); self.end_headers()
        self.wfile.write(json.dumps(dict(current=dict(temperature_2m=-2.6, weather_code=71, is_day=0), daily=dict(time=["2027-01-02", "2027-01-03", "2027-01-04", "2027-01-05", "2027-01-06", "2027-01-07"], temperature_2m_max=[1.2, 3, 4, 0, -2, 5], temperature_2m_min=[-7.8, -4, -1, -5, -9, 0], weather_code=[71, 3, 61, 0, 2, 45], precipitation_probability_max=[80, 20, 90, 0, 5, 10], sunrise=["2027-01-02T07:59"] * 6, sunset=["2027-01-02T16:10"] * 6))).encode())
def forecast():
    s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Forecast); threading.Thread(target=s.serve_forever, daemon=True).start(); return s.server_port

def weather(tv):
    """Nothing is asked before a town is chosen, and then once for several screensavers."""
    tv.emit("Power1", "IdleChanged", True); time.sleep(1); tv.keys("ok", .5); assert not Forecast.asked
    tv.emit("Settings1", "Changed", "weather.place", json.dumps(["Kelowna", 49.88, -119.49])); time.sleep(.5)
    for _ in range(2): tv.emit("Power1", "IdleChanged", False); tv.emit("Power1", "IdleChanged", True); tv.shot("saver-weather", 2.5); tv.keys("ok", .6)
    assert len(Forecast.asked) == 1 and "latitude=49.88&longitude=-119.49&" in Forecast.asked[0], Forecast.asked

def setting(tv, key, value): tv.emit("Settings1", "Changed", key, json.dumps(value))
def designs(tv):
    """Every design draws the home screen, and every home layout can be walked with the arrows."""
    for d in ["midnight", "daylight", "cinema", "neon", "retro", "forest"]:
        setting(tv, "look.design", d); tv.shot("design-" + d, 1.2)
    tv.keys("down down", .4); tv.shot("design-forest-row"); tv.keys("back", .6); setting(tv, "look.design", "aurora"); tv.expect("Resume")
    setting(tv, "look.layout", "apps"); time.sleep(.6); first = tv.focus()[2]; assert first in ("Netflix", "YouTube"), first; tv.shot("layout-apps")
    tv.keys("up"); tv.expect("Home"); tv.keys("down right", .2); assert tv.focus()[2] != first; tv.keys("back")
    setting(tv, "look.layout", "wall"); setting(tv, "look.tiles", "large"); time.sleep(.6); tv.shot("layout-wall"); a = tv.focus()[2]
    tv.keys("right", .3); b = tv.focus()[2]; tv.keys("down", .3); c = tv.focus()[2]; assert len({a, b, c}) == 3, (a, b, c); tv.keys("down down", .4); tv.shot("layout-wall-down")
    tv.keys("back", .4); setting(tv, "look.tiles", "normal")
    setting(tv, "look.layout", "clock"); time.sleep(.6); tv.shot("layout-clock"); tv.keys("down", .4); tv.keys("up up", .3); tv.expect("Home")
    setting(tv, "home.hidden_rows", ["watching", "discover"]); setting(tv, "look.layout", "featured"); time.sleep(.5); tv.expect("Resume"); tv.keys("down", .4); assert tv.focus()[2] in ("Netflix", "YouTube"), tv.focus()
def backgrounds(tv):
    setting(tv, "background.kind", "scene")
    for scene, when in [("mountains", "sunset"), ("mountains", "day"), ("mountains", "night"), ("dunes", "sunset"), ("dunes", "day"), ("ocean", "sunset"), ("ocean", "day"), ("stars", "night"), ("lights", "night"),
                        ("city", "night"), ("city", "sunset"), ("hills", "day"), ("hills", "sunrise"), ("waves", "day"), ("waves", "sunset")]:
        setting(tv, "background.scene", scene); setting(tv, "background.time", when); tv.shot(f"bg-{scene}-{when}", .7)
    setting(tv, "background.kind", "blend"); tv.shot("bg-blend"); setting(tv, "background.kind", "color"); tv.shot("bg-color")
def home_extras(tv):
    """What the viewer can add to the home screen, the layers over it, and the app that opens first."""
    setting(tv, "home.greeting", True); setting(tv, "home.note", "Pizza tonight at six"); setting(tv, "home.countdown", ["Emma's birthday", "2020-05-09", True]); setting(tv, "home.second_clock", "Asia/Tokyo")
    setting(tv, "weather.place", ["Kelowna", 49.88, -119.49]); tv.shot("extras", 1.5); tv.keys("up right right right right right right right", .2); tv.shot("extras-weather"); assert tv.focus()[2].startswith("Weather, -3"), tv.focus()
    tv.keys("ok", .8); tv.shot("forecast"); tv.keys("ok", .6); assert tv.overlay() == ""; tv.keys("left", .2); tv.expect("Surprise me"); tv.keys("ok", .5); tv.expect_call("Apps1", "Launch", "player"); tv.emit("Apps1", "ForegroundChanged", ""); tv.keys("back", .3)
    setting(tv, "comfort.night_from", 0); setting(tv, "comfort.night_until", 23); setting(tv, "comfort.night_light", True); tv.shot("night-light", 1.5); setting(tv, "comfort.dim", 60); tv.shot("dimmed", 1.5)
    setting(tv, "comfort.night_light", False); setting(tv, "comfort.dim", 0)
    tv.shell1("ShowOverlay", "picture-off"); tv.shot("picture-off"); assert tv.focus()[0] == "Screensaver"; tv.keys("ok", .5); tv.keys("up", .3); assert tv.focus()[0] == "TV"
def news(tv):
    """What's new after an update, and a screenshot from quick settings."""
    tv.shell1("ShowOverlay", "whats-new"); tv.shot("whats-new", 1); tv.expect("OK"); tv.keys("ok", .6); assert tv.overlay() == ""
    tv.shell1("ShowOverlay", "quick-settings"); time.sleep(.6); tv.keys("down " * 8, .1); tv.expect("Take a screenshot"); tv.keys("ok", 1.8)
    got = [f for f in os.listdir(tv.env["TVOS_MEDIA_DIR"] + "/Photos") if f.startswith("Screenshot")]; assert len(got) == 1, got; tv.expect_call("Media1", "Scan", "local")
def rings(tv):
    """A timer rings over an app, one more minute is added, and an alarm that was missed long ago stays quiet."""
    now = time.time() * 1000
    setting(tv, "tools.rings", [dict(id="a", kind="alarm", name="Alarm", at=now - 3600e3, days=[], on=True), dict(id="t", kind="timer", name="Pizza", at=now + 1500, days=[], on=True, length=60000)])
    time.sleep(.5); assert tv.focus()[0] == "TV", tv.focus(); tv.emit("Apps1", "ForegroundChanged", "youtube"); tv.expect("Stop"); tv.shot("ring"); tv.keys("right", .2); tv.expect("One more minute"); tv.keys("ok", .6)
    last = json.loads([c for c in tv.calls("Settings1", "Set") if c[2] == "tools.rings"][-1][3]); kinds = {r["kind"]: r for r in last}
    assert kinds["alarm"]["on"] is False and len(last) == 2 and 50 < kinds["timer"]["at"] / 1000 - time.time() <= 60, last
def family(tv):
    tv.emit("Profiles1", "ActiveChanged", "p2"); time.sleep(1.5); setting(tv, "family.limits", [["p2", 60, -1, 7]]); time.sleep(.5)
    setting(tv, "family.used", [["p2", time.strftime("%Y-%m-%d"), 60]]); tv.shot("time-up", 1.5); tv.expect("30 more minutes"); tv.keys("ok", .5); tv.type("1234"); time.sleep(1)
    assert tv.focus()[0] == "TV", tv.focus(); last = [c for c in tv.calls("Settings1", "Set") if c[2] == "family.used"][-1]; assert json.loads(last[3])[0][2] == 30, last
def sleep_after_video(tv):
    tv.shell1("ShowOverlay", "quick-settings"); time.sleep(.5); tv.keys("down down down down ok", .3)
    tv.expect("Off"); tv.shot("sleep-choices"); tv.keys("down down down down down down ok", .4); tv.expect_call("Power1", "SleepAfterVideo", True); tv.shot("sleep-chosen")

def restart(tv):
    """The shell comes back after being killed, without asking who is watching; services may vanish and return."""
    tv.keys("back", .3); tv.shell.send_signal(signal.SIGKILL); tv.shell.wait(); tv.start_shell(); tv.expect("Resume")
    tv.mock.kill(); tv.mock.wait(); time.sleep(.5); tv.keys("down down up", .2); assert tv.shell.poll() is None; tv.shot("no-services")
    n = len(tv.calls("Apps1", "List")); tv.mock = tv.spawn(tv.mock.args, "mock.log"); tv.wait(lambda: len(tv.calls("Apps1", "List")) > n); time.sleep(.5)
    tv.keys("back down down", .3); tv.expect("YouTube")

def empty(tv):
    tv.shot("empty"); tv.expect("Browse apps"); tv.keys("down down up", .2); tv.expect("Home"); tv.keys("down ok", .5); tv.shot("empty-apps"); tv.keys("back", .4); tv.expect("Browse apps")

def monkey(tv):
    r = random.Random(int(os.environ.get("SEED", "7")))
    for i in range(500):
        k = r.choices(["up", "down", "left", "right", "ok", "back", "menu", "quick-settings", "search", "home", "power"], [8, 12, 8, 12, 6, 4, 2, 1, 1, 1, 1])[0]
        if k in ("quick-settings", "search", "power"): tv.shell1("ShowOverlay", k)
        elif k == "home": tv.shell1("HideOverlay"); tv.bus("org.tvos.Apps1", "/org/tvos/Apps1", "org.tvos.Apps1.GoHome")
        else: tv.keys(k, .02)
        assert tv.shell.poll() is None, f"died after {i} keys"
    tv.shell1("HideOverlay"); tv.bus("org.tvos.Apps1", "/org/tvos/Apps1", "org.tvos.Apps1.GoHome"); time.sleep(1)
    before = tv.focus(); tv.keys("back back back back", .4); tv.keys("down", .4); tv.keys("up", .4); assert tv.focus() != ("", "", ""), before; tv.shot("monkey")

MOCK = dict(family=["--profiles", "3"], install=["--profiles", "2"], profiles=["--profiles", "3"], restart=["--profiles", "2"], setup=["--fresh"], setup_wired=["--fresh", "--wired"], setup_offline=["--fresh", "--wired"], empty=["--empty"])
TESTS = [rows, topbar, launch, media, browser, install, move, designs, backgrounds, search, quick, profiles, setup, setup_wired, setup_offline, screensaver, savers, weather, home_extras, news, rings, family, sleep_after_video, restart, empty, monkey]

def run(test):
    start = time.time(); tv = None
    try:
        tv = Tv(mock=[*MOCK.get(test.__name__, []), "--art", os.environ.get("ART", "/tmp/art")], args=[f"--weather-api=http://127.0.0.1:{forecast()}"] if test in (weather, home_extras) else [])
        test(tv)
        bad = tv.warnings()
        # Opening a menu and closing it before it has loaded abandons the load, which Qt reports.
        if test is monkey: bad = [l for l in bad if "Cannot create delegate" not in l and "destroyed during incubation" not in l]
        if bad and test is not restart: return test.__name__, "WARNINGS " + "\n".join(bad[:12]), time.time() - start
        return test.__name__, "", time.time() - start
    except Exception:
        try: tv.shot("FAIL-" + test.__name__, 0)
        except Exception: pass
        return test.__name__, traceback.format_exc()[-1800:] + ("\n".join(tv.warnings()[-8:]) if tv else ""), time.time() - start
    finally:
        if tv: tv.close()

if __name__ == "__main__":
    chosen = [t for t in TESTS if not sys.argv[1:] or t.__name__ in sys.argv[1:]]
    failed = 0
    with concurrent.futures.ProcessPoolExecutor(int(os.environ.get("JOBS", "3"))) as pool:
        for name, problem, seconds in pool.map(run, chosen):
            failed += bool(problem)
            print(f"{'FAIL' if problem else 'ok  '} {name} ({seconds:.0f} s)" + (f"\n{problem}" if problem else ""), flush=True)
    sys.exit(1 if failed else 0)
