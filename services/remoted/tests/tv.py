"""The TV's half of the phone remote test: real tvos-remoted, settingsd and Settings in a headless sway; Input1 and Shell1 are stand-ins.
Scans the code on the screen with zbarimg, writes what it says to OUT/url, and types what the phone (phone.mjs) sends.
Usage: tv.py BIN_DIR SETTINGS_APP OUT_DIR    Needs sway, grim, wtype, zbar-tools, python3-dbusmock."""
import json, os, subprocess, sys, time
BIN, APP, OUT = sys.argv[1:4]
sys.argv = ["run.py", APP, BIN + "/tvos-settingsd", OUT, "none"]
HERE = os.path.dirname(os.path.abspath(__file__))
exec(compile(open(HERE + "/../../../apps/settings/tests/run.py").read().split("\ntry:\n")[0], "run.py", "exec"))

def until(name, t=40): return wait(lambda: os.path.exists(f"{OUT}/{name}"), t)
def tell(name, text=""): open(f"{OUT}/{name}.tmp", "w").write(text); os.rename(f"{OUT}/{name}.tmp", f"{OUT}/{name}")
def listening(): return ":2256 " in "".join(l for l in open("/proc/net/tcp") if l.split()[3] == "0A")      # 8790
try:
    with open(T + "/sway.conf", "w") as f: f.write("output * mode 1920x1080\ndefault_border none\nxwayland disable\nfor_window [app_id=\".*\"] fullscreen enable\n")
    run("sway", "-c", T + "/sway.conf", log="sway")
    os.environ["WAYLAND_DISPLAY"] = wait(lambda: next(n for n in sorted(os.listdir(T)) if n.startswith("wayland-") and not n.endswith("lock")) if any(n.startswith("wayland-") for n in os.listdir(T)) else None)
    run("wtype", "-s", "3600000", log="wtype")
    apps = mock(SES, "Apps1", [("List", "", "s", "ret = %r" % json.dumps([dict(id="youtube", name="YouTube", installed=True, color="#ff0000", kind="native"), dict(id="x", name="Not here", installed=False)])), ("Launch", "ss", "", "")])
    mock(SES, "Media1", [("Scan", "s", "", "")])
    inp = mock(SYS, "Input1", [("Press", "s", "", ""), ("ListDevices", "", "s", "ret = '[]'"), ("Configure", "s", "", "")], {"Keymap": "native", "CecAvailable": False})
    shell = mock(SES, "Shell1", [("Toast", "ss", "", "")])
    run(DAEMON, log="settingsd"); wait(lambda: api("Settings1").GetAll(""))
    remoted = run(BIN + "/tvos-remoted", log="remoted"); wait(lambda: api("Remote1").Status())
    check("no open port before pairing", listening(), False)
    start("phone"); shot("phone-empty")
    keys("ok"); time.sleep(1); shot("pairing")
    check("the port opens for pairing", listening())
    url = subprocess.run(["zbarimg", "-q", "--raw", OUT + "/pairing.png"], capture_output=True, text=True).stdout.strip()
    check("the code on the screen can be scanned", url.startswith("http://") and "#" in url)
    if "#" not in url: print(warnings())
    tell("url", url)
    check("the phone paired", until("paired"))
    shot("phone-paired")
    st = json.loads(api("Remote1").Status()); check("one phone, pairing over", (len(st["phones"]), st["pairing"]), (1, False))
    check("keys file is private", oct(os.stat(T + "/state/phones.json").st_mode & 0o777), "0o600")
    check("the TV says so", wait(lambda: "can now control the TV" in log("Shell1")))
    start("time"); keys("ok"); time.sleep(.6)                      # the TV's name: a text field
    tell("type")
    check("the phone typed", until("typed")); time.sleep(.6); shot("typed")
    tell("submit"); until("submitted"); time.sleep(.8)
    check("text arrived", str(json.loads(api("Settings1").Get("system.name"))), "Living Room TV Åsa & co")
    pressed = [l.split('"')[1] for l in log("Input1").splitlines() if " Press " in l]
    check("keys, in order", pressed[:5], ["up", "ok", "menu", "home", "volume_up"])
    check("holding repeats", pressed.count("down") >= 4)
    tell("more"); check("the phone used apps, links, photos and lists", until("mored"))
    asked = [l for l in log("Apps1").splitlines() if " Launch " in l]
    check("app and video opened", len(asked) == 2 and '"youtube" "{}"' in asked[0] and "watch?v=dQw4w9WgXcQ" in asked[1]); print(asked)
    get = lambda k: json.loads(api("Settings1").Get(k)); photo = get("background.photo")
    check("photo is the background", (get("background.kind"), subprocess.run(["file", "-b", photo], capture_output=True, text=True).stdout[:4] if photo else ""), ("photo", "JPEG"))
    check("line on the list", get("tools.lists")[0], ["Shopping", [["Milk & bread", False]]])
    remoted.kill(); remoted.wait(); run(BIN + "/tvos-remoted", log="remoted"); wait(lambda: api("Remote1").Status()); wait(listening)
    tell("restarted"); check("works after a restart without pairing", until("again"))
    api("Remote1").SetEnabled(False); time.sleep(.3)
    check("switched off closes the port", listening(), False)
    api("Remote1").SetEnabled(True); wait(listening)
    api("Remote1").Forget(st["phones"][0]["id"]); tell("forgotten"); check("a removed phone is refused", until("refused"))
    for l in warnings(): print("app:", l)
    print(log("remoted"))
finally:
    for p in procs[::-1]:
        try: os.kill(p, 15) if isinstance(p, int) else p.kill()
        except OSError: pass
print("FAILED: " + ", ".join(fails) if fails else "all passed"); sys.exit(bool(fails))
