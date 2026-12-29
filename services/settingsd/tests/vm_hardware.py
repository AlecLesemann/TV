"""Runs in a VM as root: settingsd with real NetworkManager and simulated radios, real display modes (vkms) and a sound card.
`dialog` drives the resolution question in the settings app; `keys` presses keys on emulated devices, through inputd,
the kernel, libinput and sway's global bindings (KEYS=50-keys.conf), to tvosctl.
Usage: vm_hardware.py DIR_WITH_BINARIES screen|wifi|dialog|keys"""
import glob, json, os, subprocess, sys, time
import dbus
BIN, PART, fails = sys.argv[1], sys.argv[2], []
def check(name, got, want=True):
    ok = got == want
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else f": got {got!r}, want {want!r}"), flush=True)
    if not ok: fails.append(name)
def wait(f, t=10):
    end = time.time() + t
    while True:
        try:
            if r := f(): return r
        except (dbus.DBusException, IndexError, KeyError): pass
        if time.time() > end: return None
        time.sleep(.1)
sh = lambda c: subprocess.run(c, shell=True, capture_output=True, text=True).stdout.strip()
bg = lambda c, log: subprocess.Popen(c, shell=True, stdout=open(f"/tmp/{log}", "w"), stderr=subprocess.STDOUT)

T = "/run/tv"; os.makedirs(T, 0o700, exist_ok=True); os.makedirs("/var/lib/tvos-system/network", exist_ok=True)
os.environ.update(XDG_RUNTIME_DIR=T, TVOS_STATE_DIR="/var/lib/tvos", LIBSEAT_BACKEND="seatd", WLR_RENDERER="pixman", WLR_DRM_DEVICES=sorted(glob.glob("/dev/dri/card*"))[0])
os.makedirs("/var/lib/tvos", exist_ok=True)
if PART != "keys": os.environ["WLR_LIBINPUT_NO_DEVICES"] = "1"
out = subprocess.run(["dbus-daemon", "--session", "--fork", "--print-address=1"], capture_output=True, text=True).stdout.split(); os.environ["DBUS_SESSION_BUS_ADDRESS"] = out[0]
bg("seatd", "seatd.log"); bg("NetworkManager -n", "nm.log"); time.sleep(.5)
os.environ["PATH"] = BIN + ":" + os.environ["PATH"]   # tvosctl
open("/tmp/sway.conf", "w").write("default_border none\n" + (f"include {BIN}/50-keys.conf\n" if PART == "keys" else ""))
bg("sway -c /tmp/sway.conf", "sway.log")
for p in ("pipewire", "pipewire-pulse", "wireplumber"): bg(p, p + ".log")
bg("dbus-monitor --session", "mon.log"); seen = lambda: open("/tmp/mon.log").read()
bg(BIN + "/tvos-settingsd", "settingsd.log")
SES = dbus.SessionBus(); check("started", bool(wait(lambda: SES.name_has_owner("org.tvos.System1"))))
api = lambda n: dbus.Interface(SES.get_object("org.tvos." + n, "/org/tvos/" + n), "org.tvos." + n)
N, D, A, S = api("Network1"), api("Display1"), api("Audio1"), api("Settings1")

# Ethernet only, as on the OptiPlex
s = wait(lambda: (x := json.loads(N.Status()))["state"] == "online" and x["address"] and x, 25); print("     ", json.loads(N.Status()))
check("ethernet", [s and s["kind"], s and s["wifi_available"]], ["ethernet", False])

def screen():
    # A display that prefers one mode and offers others
    cur = lambda: (lambda c: (c["width"], c["height"]))(json.loads(D.List())[0]["current"])
    o = wait(lambda: json.loads(D.List())[0]); print("     ", o["name"], o["current"], o["scale"], len(o["modes"]), "modes")
    first = cur(); modes = {(m["width"], m["height"]): m["refresh"] for m in o["modes"]}
    want = next(m for m in ((1920, 1080), (1280, 720)) if m in modes and m != first)
    D.SetMode(o["name"], *want, modes[want], 3); check("mode changed", bool(wait(lambda: cur() == want)))
    check("goes back without an answer", bool(wait(lambda: cur() == first, 8)))
    D.SetMode(o["name"], *want, modes[want], 5); time.sleep(.5); D.Confirm(); time.sleep(5.5); check("stays when confirmed", [cur(), str(S.Get("display.preferred_mode")).split("@")[0]], [want, '"%dx%d' % want])
    check("scale", round(json.loads(D.List())[0]["scale"], 2), round(min(want[0] / 1920, want[1] / 1080), 2))
    if (3840, 2160) in modes: D.SetMode(o["name"], 3840, 2160, modes[(3840, 2160)], 0); check("4K has scale 2", bool(wait(lambda: json.loads(D.List())[0]["scale"] == 2)))
    S.Set("display.preferred_mode", '"auto"'); check("automatic again", bool(wait(lambda: cur() == first)))
    try: D.SetMode(o["name"], 123, 45, 60.0, 0); check("odd mode refused", 0)
    except dbus.DBusException as e: check("odd mode refused", e.get_dbus_name(), "org.tvos.Error.InvalidArgument")

    # A sound card
    l = wait(lambda: [x for x in json.loads(A.List()) if x["default"]], 15); print("     ", json.loads(A.List())); check("sound card in use", bool(l))
    A.SetVolume(35); check("card volume", bool(wait(lambda: " 35%" in sh("pactl get-sink-volume @DEFAULT_SINK@"))))
    sh("modprobe snd-aloop"); more = wait(lambda: len(x := json.loads(A.List())) > len(l) and x, 15); print("     ", more); check("second card appears", bool(more))
    if more:
        other = [x for x in more if not x["default"]][0]; A.SetDefault(other["id"]); check("switching", bool(wait(lambda: [x for x in json.loads(A.List()) if x["default"]][0]["id"] == other["id"])))
        check("volume follows", bool(wait(lambda: " 35%" in sh("pactl get-sink-volume @DEFAULT_SINK@"))))

def wifi():
    # Plug in a Wi-Fi adapter: hwsim gives two radios, one is the router
    sh("modprobe mac80211_hwsim radios=2"); time.sleep(1); print("     ", sh("ls /sys/class/net"))
    sh("nmcli device set wlan1 managed no; ip addr add 10.9.0.1/24 dev wlan1; ip link set wlan1 up")
    open("/tmp/ap.conf", "w").write("interface=wlan1\ndriver=nl80211\nssid=Home WiFi\nhw_mode=g\nchannel=1\nwpa=2\nwpa_key_mgmt=WPA-PSK\nrsn_pairwise=CCMP\nwpa_passphrase=correct horse\n")
    bg("hostapd /tmp/ap.conf", "ap.log"); time.sleep(1); sh("ip addr add 10.9.0.1/24 dev wlan1")
    bg("dnsmasq -d -i wlan1 --bind-interfaces -p 0 --dhcp-range=10.9.0.10,10.9.0.20", "dhcp.log")
    check("adapter noticed", bool(wait(lambda: json.loads(N.Status())["wifi_available"])))
    def nets():
        N.Scan(); time.sleep(1); return [x for x in json.loads(N.Networks()) if x["ssid"] == "Home WiFi"]
    n = wait(nets, 25); print("     ", n); check("network found", n and [n[0]["secure"], n[0]["saved"], n[0]["active"]], [True, False, False])
    N.Connect("Home WiFi", "short"); check("short password", bool(wait(lambda: "at least 8 characters" in seen())))
    N.Connect("Home WiFi", "wrong password"); check("wrong password", bool(wait(lambda: "The password may be wrong" in seen() or "Could not connect" in seen(), 60) and "may be wrong" in seen()))
    print("     ", [l for l in seen().splitlines() if "string" in l][-2:]); check("wrong one is not saved", [x["saved"] for x in json.loads(N.Networks()) if x["ssid"] == "Home WiFi"], [False])
    N.Connect("Home WiFi", "correct horse"); check("joined", bool(wait(lambda: [x for x in json.loads(N.Networks()) if x["active"]], 40)))
    sh("nmcli device disconnect $(ls /sys/class/net | grep -E '^e' | head -1)")
    s = wait(lambda: (x := json.loads(N.Status()))["kind"] == "wifi" and x["address"] and x, 20); print("     ", s); check("status over Wi-Fi", s and [s["ssid"], s["state"]], ["Home WiFi", "online"])
    check("saved on the data partition", len(os.listdir("/var/lib/tvos-system/network")) >= 1)
    N.SetWifiEnabled(False); check("Wi-Fi off", bool(wait(lambda: (x := json.loads(N.Status()))["state"] == "offline" and not x["wifi_enabled"], 20)))
    N.SetWifiEnabled(True); check("reconnects by itself", bool(wait(lambda: json.loads(N.Status())["kind"] == "wifi", 40)))
    N.Forget("Home WiFi"); check("forgotten", bool(wait(lambda: json.loads(N.Status())["kind"] == "none")))

def mock(name, *methods):
    bg(f"python3 -m dbusmock --session org.tvos.{name} /org/tvos/{name} org.tvos.{name}", name + ".log")
    m = wait(lambda: dbus.Interface(SES.get_object("org.tvos." + name, "/org/tvos/" + name), "org.freedesktop.DBus.Mock"))
    for n, i in methods: m.AddMethod("org.tvos." + name, n, i, "", "")
def display():
    os.environ.update(WAYLAND_DISPLAY=wait(lambda: [f for f in os.listdir(T) if f.startswith("wayland-") and "lock" not in f][0]), QT_QPA_PLATFORM="wayland", QT_QUICK_BACKEND="software", QT_FORCE_STDERR_LOGGING="1")

def dialog():
    display(); mode = lambda: (lambda c: "%dx%d" % (c["width"], c["height"]))(json.loads(D.List())[0]["current"])
    wait(lambda: json.loads(D.List())); first = mode(); saved = lambda: json.loads(S.Get("display.preferred_mode"))
    bg("wtype -s 3600000", "wtype.log"); bg(BIN + "/qtb/apps/settings/tvos-settings --options '{\"page\":\"display\"}'", "app.log")
    def shot(n): print(f"PNG {n} " + sh("grim -s 0.5 - | base64 -w0")) if os.path.exists(BIN + "/shots") else None
    def keys(*names, gap=1):
        for n in names: sh("wtype -k " + n); time.sleep(gap)
    wait(lambda: "tvos-settings" in sh("swaymsg -t get_tree -s $(ls /run/tv/sway-ipc.*)"), 25); time.sleep(5); shot("start")
    keys("Return", "Down"); shot("list"); keys("Return"); shot("chosen"); check("choosing a resolution changes it", bool(wait(lambda: mode() != first)))
    tried = mode(); check("not saved before the answer", saved(), "auto")
    check("goes back when nobody answers", bool(wait(lambda: mode() == first, 25))); check("still automatic", saved(), "auto")
    time.sleep(2); keys("Return", "Down", "Return"); wait(lambda: mode() == tried); time.sleep(2)
    keys("Return"); check("Keep it saves it", bool(wait(lambda: saved().startswith(tried)))); time.sleep(16); check("and it stays", mode(), tried)
    keys("Return", *["Up"] * 6, "Return", gap=.6); check("automatic again", bool(wait(lambda: saved() == "auto" and mode() == first)))
    log = [l for l in open("/tmp/app.log").read().splitlines() if "qml" in l]; check("no warnings", log, [])

def keys():
    mock("Apps1", ("GoHome", "")); mock("Shell1", ("ShowOverlay", "s"))
    bg(BIN + "/tvos-inputd", "inputd.log"); wait(lambda: dbus.SystemBus().name_has_owner("org.tvos.Input1")); wait(lambda: [x for x in json.loads(A.List()) if x["default"]], 15)
    calls = lambda: sorted((float(l.split()[0]), l.split(" ", 1)[1].strip().replace('"', "")) for n in ("Apps1", "Shell1") for l in open(f"/tmp/{n}.log") if "GoHome" in l or "ShowOverlay" in l)
    def press(what, *keys, dev=""):
        n = len(calls()); sh(f"{BIN}/tvos-fakeremote {dev} " + " ".join(keys)); time.sleep(1.5); return [c for _, c in calls()[n:]]
    vol = lambda: int(sh("pactl get-sink-volume @DEFAULT_SINK@").split("%")[0].split()[-1])
    home, over = ["GoHome"], lambda n: ["ShowOverlay " + n]
    A.SetVolume(40); time.sleep(.5)
    check("Home", press("home", "home"), home); check("Home held", press("quick", "home:900"), over("quick-settings"))
    check("Back held", press("back", "back:1200"), home); check("Search", press("search", "search"), over("search"))
    check("Power", press("power", "power"), over("power"))
    press("v", "volup", "volup"); check("volume up", vol(), 50); press("v", "voldown"); check("volume down", vol(), 45)
    press("v", "volup:1200"); time.sleep(2); print("      volume after holding", vol()); check("volume held", 55 <= vol() <= 85); press("m", "mute"); check("mute", bool(wait(lambda: "yes" in sh("pactl get-sink-mute @DEFAULT_SINK@"))))
    kb = "--keyboard"
    check("Windows key", press("s", "super", dev=kb), home)
    S.Set("power.button_action", '"off"'); check("power set to off does not open the menu", press("p", "power"), [])

{"screen": screen, "wifi": wifi, "dialog": dialog, "keys": keys}[PART]()
print("--- settingsd\n" + open("/tmp/settingsd.log").read()[-2500:])
if fails: print("--- nm\n" + sh("grep -iE 'warn|error|fail' /tmp/nm.log | tail -8"), "--- sway\n" + open("/tmp/sway.log").read()[-900:])
print("FAILED: " + ", ".join(fails) if fails else "ALL PASSED"); sys.exit(bool(fails))
