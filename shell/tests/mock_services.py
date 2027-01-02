#!/usr/bin/env python3
"""Stand-in for appd, mediad and settingsd on the session bus, for running the shell alone.

Usage: mock_services.py [--fresh] [--profiles N] [--empty]     Calls are logged to stdout as JSON lines.
Test hooks: org.tvos.Mock1 at /org/tvos/Mock1: Emit(service, signal, json args), Set(path, json).
"""
import argparse, json, os, sys, time
import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../..")
opts = argparse.ArgumentParser()
opts.add_argument("--fresh", action="store_true"); opts.add_argument("--wired", action="store_true", help="no Wi-Fi adapter"); opts.add_argument("--empty", action="store_true")
opts.add_argument("--profiles", type=int, default=1); opts.add_argument("--art", default="")
opts.add_argument("--catalog", default="", help="folder of real app manifests"); opts.add_argument("--no-banners", action="store_true")
opts.add_argument("--only", default="", help="comma-separated services to provide, when others run for real")
opts = opts.parse_args()
now = int(time.time())
DRM = dict(drm="widevine", subscription=True, needs="chrome")

def app(id, name, category, color, desc, installed=True, opened=0, **kw):
    return dict(dict(id=id, name=name, kind="web", category=category, color=color, description=desc, installed=installed,
                     state="stopped", last_opened=now - opened if opened else 0, removable=True), **kw)

apps = [] if opts.empty else [
    app("youtube", "YouTube", "video", "#d6202a", "Videos, music and live streams from around the world.", opened=60, search_url="https://www.youtube.com/results?search_query={query}"),
    app("netflix", "Netflix", "video", "#a00d14", "Series, films and games.", opened=4000, limitations=["Up to 1080p. Not officially supported by Netflix on Linux."], **DRM),
    app("plex", "Plex", "video", "#b8860b", "Your own films and shows from a Plex server.", opened=9000, kind="flatpak"),
    app("spotify", "Spotify", "music", "#178a45", "Music and podcasts.", opened=20000),
    app("jellyfin", "Jellyfin", "video", "#5b4bb5", "Your own media from a Jellyfin server."),
    app("media", "My media", "video", "#2b6f8a", "Films, music and photos on this TV, USB drives and your network.", kind="native", removable=False),
    app("settings", "Settings", "system", "#4a5468", "Set up this TV.", kind="native", removable=False),
    app("player", "Player", "system", "#333333", "", kind="native", hidden=True),
    app("primevideo", "Prime Video", "video", "#12689c", "Films and series from Amazon.", False, limitations=["Standard definition on this device."], **DRM),
    app("disneyplus", "Disney+", "video", "#12327a", "Disney, Pixar, Marvel, Star Wars and National Geographic.", False, limitations=["Low resolution on this device (about 480p)."], **DRM),
    app("crave", "Crave", "video", "#0f6f8f", "Canadian streaming with HBO.", False, limitations=["Not supported on this device by Crave."], **DRM),
    app("twitch", "Twitch", "video", "#6c3bc4", "Live streams of games, music and more.", False),
    app("chrome", "Google Chrome", "system", "#3b6fd1", "", False, kind="runtime", terms=dict(name="Google Chrome Terms of Service", url="https://www.google.com/chrome/terms/")),
]

if opts.catalog:
    import glob
    native = [a for a in apps if a["kind"] == "native"]
    apps = []
    for f in sorted(glob.glob(f"{opts.catalog}/*/manifest.json")):
        m, d = json.load(open(f)), os.path.dirname(f)
        m = dict(m, installed=m.get("preinstalled", False), state="stopped", last_opened=0, icon_path=f"{d}/{m['icon']}" if m.get("icon") else "",
                 banner_path=f"{d}/{m['banner']}" if m.get("banner") and not opts.no_banners else "")
        if m["kind"] == "web": m["needs"] = "chrome"
        apps.append(m)
    apps += [a for a in native if a["id"] not in [x["id"] for x in apps]]

def art(n):
    p = os.path.join(opts.art, f"{n}.png")
    return "file://" + p if opts.art and os.path.exists(p) else ""
def media(id, title, subtitle, minutes, pos=0, kind="movie", n=0, played=0):
    return dict(id=id, kind=kind, title=title, subtitle=subtitle, duration_ms=minutes * 60000, position_ms=pos * 60000,
                last_played=now - played if played else 0, playable=True, poster="", backdrop=art(n))
items = [] if opts.empty else [
    media("m1", "Big Buck Bunny", "2008", 10, 4, n=1, played=500), media("m2", "Sintel", "2010", 15, 9, n=2, played=9000),
    media("m3", "Tears of Steel", "2012", 12, 0, n=3), media("m4", "Elephants Dream", "2006", 11, 0),
    media("m5", "Cosmos Laundromat", "2015", 12, 0, n=4), media("m6", "Holiday 2025", "Home video", 34, 0, kind="video"),
    media("m7", "Spring", "2019", 8, 8, played=20000), media("p1", "Beach", "", 0, kind="photo", n=1)]
profiles = [dict(id=f"p{i}", name=n, color=c, avatar="", kids=k, has_pin=bool(pin), pin=pin, allowed_apps=a) for i, (n, c, k, pin, a) in enumerate(
    [("Viewer", "#3f6fd8", False, "", None), ("Alex", "#c8553d", False, "1234", None), ("Kiddo", "#2f9e78", True, "", ["youtube", "media", "settings"])][:opts.profiles])]
keys = json.load(open(f"{ROOT}/interfaces/settings-keys.json"))
state = dict(values={k: v["default"] for k, v in keys.items()}, active="p0", foreground="", volume=40, muted=False,
             network=dict(state="online", kind="wifi", ssid="Home", strength=80, address="192.0.2.10"), sink="hdmi", slow=False, refuse=False)
state["values"]["system.setup_complete"] = not opts.fresh
if opts.fresh: state["network"] = dict(state="offline", kind="none")
class Err(Exception): pass
def find(id):
    for a in apps:
        if a["id"] == id: return a
    raise Err("NotFound", f"No app {id}")
def results(q, seq, make):
    q = q.lower()
    return [make(x, 1.0 if t.lower().startswith(q) else 0.6) for x in seq for t in [x.get("name") or x["title"]] if q in t.lower() and not x.get("hidden") and x["kind"] != "runtime"]

def launch(id, options):
    a = find(id)
    if not a["installed"]: raise Err("NotFound", "Not installed")
    if state["refuse"]: raise Err("Failed", "It took too long to start.")
    if a.get("needs"): raise Err("NotSupported", "Needs the browser")
    a["state"] = "starting"; emit("Apps1", "StateChanged", id, "starting", "")
    def up():
        if a["state"] != "starting": return False
        a["state"] = "running"; a["last_opened"] = int(time.time()); state["foreground"] = id
        emit("Apps1", "StateChanged", id, "running", ""); emit("Apps1", "ForegroundChanged", id); emit("Apps1", "AppsChanged"); return False
    if not state["slow"]: GLib.timeout_add(600, up)
def close(id):
    a = find(id); a["state"] = "stopped"; emit("Apps1", "StateChanged", id, "stopped", ""); emit("Apps1", "AppsChanged")
    if state["foreground"] == id: home()
def home(): state["foreground"] = ""; emit("Apps1", "ForegroundChanged", "")
def install(id):
    a = find(id); step = [0]
    def tick():
        if state["slow"]: emit("Apps1", "InstallProgress", id, 40, ""); return True
        step[0] += 25; emit("Apps1", "InstallProgress", id, step[0], "")
        if step[0] < 100: return True
        a["installed"] = True; a["update_available"] = False
        if id == "chrome":
            for x in apps: x.pop("needs", None)
        emit("Apps1", "AppsChanged"); return False
    GLib.timeout_add(300, tick)
def uninstall(id): find(id)["installed"] = False; emit("Apps1", "AppsChanged")
def volume(v=None, muted=None):
    if v is not None: state["volume"] = max(0, min(100, v)); state["muted"] = False
    if muted is not None: state["muted"] = muted
    emit("Audio1", "VolumeChanged", state["volume"], state["muted"])
def activate(id, pin):
    p = next(p for p in profiles if p["id"] == id)
    if p["pin"] != pin: raise Err("Denied", "Wrong PIN")
    state["active"] = id; emit("Profiles1", "ActiveChanged", id)
def create(j):
    p = dict(dict(avatar="", kids=False, has_pin=False, pin="", allowed_apps=None, color="#6d7a92"), **json.loads(j), id=f"p{len(profiles)}")
    profiles.append(p); emit("Profiles1", "ProfilesChanged"); return p["id"]
def update(id, j): next(p for p in profiles if p["id"] == id).update(json.loads(j)); emit("Profiles1", "ProfilesChanged")
def setkey(k, v): state["values"][k] = json.loads(v); emit("Settings1", "Changed", k, v)
def connect(ssid, password):
    def done():
        if password == "wrongpass": emit("Network1", "ConnectFailed", ssid, "The password isn't right."); return False
        state["network"] = dict(state="online", kind="wifi", ssid=ssid, strength=80); emit("Network1", "StatusChanged", json.dumps(state["network"])); return False
    GLib.timeout_add(500, done)
def install_os(disk, confirm):
    if disk != confirm: raise Err("Invalid", "confirm")
    steps = iter([(5, "Preparing the disk"), (40, "Copying the system"), (75, "Copying the system"), (95, "Making it start by itself"), (100, "")])
    def tick():
        s = next(steps, None)
        if s: emit("Installer1", "Progress", *s)
        return s is not None
    GLib.timeout_add(700, tick)
J = json.dumps
handlers = {
    "Apps1": dict(List=lambda: J(apps), Get=lambda i: J(find(i)), Launch=launch, Close=close, GoHome=home, Install=install, Uninstall=uninstall, Update=install,
                  Search=lambda q, n: J(results(q, apps, lambda a, s: dict(provider="apps", id=a["id"], title=a["name"], subtitle=a["description"], score=s, action=dict(app=a["id"]))) + [
                      dict(provider="apps", id=a["id"] + ":search", title=f"Search {a['name']}", subtitle="Opens the app", score=.2, action=dict(app=a["id"], options={})) for a in apps if a.get("search_url") and a["installed"]])),
    "Media1": dict(Browse=lambda p, o, n: J(dict(total=len(items), items=items)), Sources=lambda: "[]", Scan=lambda s: None,
                   ContinueWatching=lambda n: J([i for i in items if 0 < i["position_ms"] < i["duration_ms"]]), Recent=lambda n: J([i for i in items if i["last_played"]]),
                   Search=lambda q, n: J(results(q, items, lambda m, s: dict(provider="media", id=m["id"], title=m["title"], subtitle=m["subtitle"], image=m["backdrop"], score=s, action=dict(app="player", options=dict(media=m["id"])))))),
    "Profiles1": dict(List=lambda: J([{k: v for k, v in p.items() if k != "pin"} for p in profiles]), Activate=activate, Create=create, Update=update,
                      CheckPin=lambda i, pin: next(p for p in profiles if p["id"] == i)["pin"] == pin),
    "Settings1": dict(Get=lambda k: J(state["values"][k]), GetAll=lambda p: J({k: v for k, v in state["values"].items() if k.startswith(p)}), Set=setkey),
    "Audio1": dict(List=lambda: J([dict(id="hdmi", name="TV (HDMI)", default=state["sink"] == "hdmi"), dict(id="analog", name="Headphones", default=state["sink"] == "analog")]),
                   SetDefault=lambda i: state.update(sink=i), StepVolume=lambda d: volume(state["volume"] + d), SetVolume=lambda v: volume(v), ToggleMute=lambda: volume(muted=not state["muted"])),
    "Network1": dict(Status=lambda: J(state["network"]), Scan=lambda: emit("Network1", "NetworksChanged"), Connect=connect,
                     Networks=lambda: J([] if opts.wired else [dict(ssid="Home", strength=82, secure=True, saved=False, active=False), dict(ssid="Cafe", strength=40, secure=False, saved=False, active=False)])),
    "Bluetooth1": dict(Devices=lambda: J([dict(id="1", name="Remote", kind="remote", paired=True, connected=True)])),
    "Installer1": dict(Install=install_os, Disks=lambda: J([dict(id="a", model="Samsung SSD 870", size=500107862016, removable=False, contents="Windows", is_boot_medium=False),
                       dict(id="b", model="WDC WD10EZEX", size=1000204886016, removable=False, contents="Empty", is_boot_medium=False), dict(id="usb", model="USB stick", size=16e9, removable=True, contents="", is_boot_medium=True)])),
    "Power1": dict(Sleep=lambda: None, Restart=lambda: None, PowerOff=lambda: None, SetSleepTimer=lambda m: None, SleepAfterVideo=lambda on: None),
}
props = {"Apps1": dict(Foreground=lambda: GLib.Variant("s", state["foreground"])), "Profiles1": dict(Active=lambda: GLib.Variant("s", state["active"])),
         "Audio1": dict(Volume=lambda: GLib.Variant("u", state["volume"]), Muted=lambda: GLib.Variant("b", state["muted"]))}
bus = Gio.bus_get_sync(Gio.BusType.SESSION)
infos = {}
def emit(service, signal, *args):
    sig = next(s for s in infos[service].signals if s.name == signal)
    v = GLib.Variant("(" + "".join(a.signature for a in sig.args) + ")", args) if sig.args else None
    bus.emit_signal(None, f"/org/tvos/{service}", f"org.tvos.{service}", signal, v)
def export(name):
    xml = open(f"{ROOT}/interfaces/dbus/org.tvos.{name}.xml").read()
    info = infos[name] = Gio.DBusNodeInfo.new_for_xml(xml[xml.index("<node"):]).interfaces[0]
    def call(conn, sender, path, iface, method, params, inv):
        args = params.unpack()
        print(J([name, method, *args]), flush=True)
        try:
            if method not in handlers[name]: raise Err("NotSupported", method)
            r = handlers[name][method](*args)
            out = next(m for m in info.methods if m.name == method).out_args
            inv.return_value(GLib.Variant(f"({out[0].signature})", (r,)) if out else None)
        except Err as e: inv.return_dbus_error("org.tvos.Error." + e.args[0], e.args[1])
        except Exception as e: inv.return_dbus_error("org.tvos.Error.Failed", repr(e)); print(repr(e), file=sys.stderr, flush=True)
    bus.register_object(f"/org/tvos/{name}", info, call, lambda c, s, p, i, prop: props[name][prop](), None)
    Gio.bus_own_name_on_connection(bus, f"org.tvos.{name}", 0, None, None)
for n in handlers:
    if not opts.only or n in opts.only.split(","): export(n)
MOCK = "<node><interface name='org.tvos.Mock1'><method name='Emit'><arg type='s' direction='in'/><arg type='s' direction='in'/><arg type='s' direction='in'/></method><method name='Set'><arg type='s' direction='in'/><arg type='s' direction='in'/></method></interface></node>"
def mock(conn, sender, path, iface, method, params, inv):
    a = params.unpack()
    if method == "Emit": emit(a[0], a[1], *json.loads(a[2]))
    else: state[a[0]] = json.loads(a[1])
    inv.return_value(None)
bus.register_object("/org/tvos/Mock1", Gio.DBusNodeInfo.new_for_xml(MOCK).interfaces[0], mock, None, None)
Gio.bus_own_name_on_connection(bus, "org.tvos.Mock1", 0, None, None)
GLib.MainLoop().run()
