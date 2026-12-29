"""Runs in a VM as root: settingsd with real NetworkManager and simulated radios, real display modes (vkms) and a sound card.
Usage: vm_hardware.py DIR_WITH_BINARIES screen|wifi"""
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
os.environ.update(XDG_RUNTIME_DIR=T, TVOS_STATE_DIR="/var/lib/tvos", LIBSEAT_BACKEND="seatd", WLR_RENDERER="pixman", WLR_LIBINPUT_NO_DEVICES="1", WLR_DRM_DEVICES=sorted(glob.glob("/dev/dri/card*"))[0])
os.makedirs("/var/lib/tvos", exist_ok=True)
out = subprocess.run(["dbus-daemon", "--session", "--fork", "--print-address=1"], capture_output=True, text=True).stdout.split(); os.environ["DBUS_SESSION_BUS_ADDRESS"] = out[0]
bg("seatd", "seatd.log"); bg("NetworkManager -n", "nm.log"); time.sleep(.5)
open("/tmp/sway.conf", "w").write("")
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

{"screen": screen, "wifi": wifi}[PART]()
print("--- settingsd\n" + open("/tmp/settingsd.log").read()[-2500:])
if fails: print("--- nm\n" + sh("grep -iE 'warn|error|fail' /tmp/nm.log | tail -8"), "--- sway\n" + open("/tmp/sway.log").read()[-900:])
print("FAILED: " + ", ".join(fails) if fails else "ALL PASSED"); sys.exit(bool(fails))
