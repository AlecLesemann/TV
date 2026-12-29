"""Runs inside a VM as root with real uinput, rc-loopback and vivid (HDMI-CEC) devices.
Usage: vm_input.py DIR_WITH_BINARIES. Prints one line per check and exits non-zero on failure."""
import glob, json, os, select, struct, subprocess, sys, time
import dbus

BIN = sys.argv[1]
fails = []
def check(name, got, want):
    ok = got == want
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else f": got {got}, want {want}"), flush=True)
    if not ok: fails.append(name)

def node(name):
    for d in glob.glob("/sys/class/input/event*"):
        if open(d + "/device/name").read().strip() == name: return "/dev/input/" + os.path.basename(d)

def wait(f, t=8):
    end = time.time() + t
    while time.time() < end:
        r = f()
        if r: return r
        time.sleep(.05)

N = {103:"up",108:"down",105:"left",106:"right",28:"ok",158:"back",127:"menu",164:"play",172:"home",148:"quick",217:"search",115:"volup",1:"esc",30:"a",116:"power"}
def read(fd, secs):
    out, end = [], time.time() + secs
    while (left := end - time.time()) > 0:
        if select.select([fd], [], [], left)[0]:
            b = os.read(fd, 24 * 64)
            for i in range(0, len(b), 24):
                s, u, t, c, v = struct.unpack("qqHHi", b[i:i+24])
                if t == 1 and v != 2: out.append((N.get(c, c), v, s + u / 1e6))
    return out
def taps(ev): return [k for k, v, _ in ev if v == 1]

daemon = subprocess.Popen([BIN + "/tvos-inputd"])
def bus():
    try: return dbus.SystemBus().get_object("org.tvos.Input1", "/org/tvos/Input1")
    except dbus.DBusException: return None
obj = wait(bus); assert obj, "inputd did not start"
api = dbus.Interface(obj, "org.tvos.Input1")
vr = os.open(wait(lambda: node("TVOS Virtual Remote")), os.O_RDONLY | os.O_NONBLOCK)
monitor = subprocess.Popen(["dbus-monitor", "--system", "sender=org.tvos.Input1"], stdout=subprocess.PIPE, text=True)
os.set_blocking(monitor.stdout.fileno(), False)
def signals(): 
    time.sleep(.3)
    try: return os.read(monitor.stdout.fileno(), 1 << 16).decode()
    except BlockingIOError: return ""

def remote(*keys, opts=()):
    return subprocess.Popen([BIN + "/tvos-fakeremote", "--settle", "700", *opts, *keys])
def play(*keys, opts=(), extra=.3):
    p = remote(*keys, opts=opts); ev = []
    while p.poll() is None: ev += read(vr, .1)
    return ev + read(vr, extra)

check("remote basics", taps(play("up", "down", "left", "right", "ok", "back", "menu", "play", "search", "volup")), ["up","down","left","right","ok","back","menu","play","search","volup"])
check("hold ok, home and back", taps(play("ok:700", "home", "home:700", "back:1100")), ["menu","home","quick","back","home"])
check("gamepad", taps(play("up", "stick-right", "a", "b", "guide", "start", opts=["--gamepad"])), ["up","right","ok","back","home","menu"])
check("keyboard is left alone", taps(play("a", "enter", opts=["--keyboard"])), [])
api.SetKeymap("web"); check("web keymap", taps(play("back", "ok")), ["esc","ok"])
api.SetKeymap("game"); check("game keymap", taps(play("up", "a", "guide", opts=["--gamepad"])), ["home"])
check("remote in game keymap", taps(play("up")), ["up"]); api.SetKeymap("native")

# Unplugged with a key held: nothing may stay pressed.
p = remote("up:5000"); time.sleep(1.5); ev = read(vr, .1); p.kill(); p.wait(); ev += read(vr, .5)
check("unplug releases", [(k, v) for k, v, _ in ev], [("up", 1), ("up", 0)])

# Learn a button and map it.
p = remote("wait:800", "376", "wait:1200", "376", "wait:300"); time.sleep(.6)
dev = [d for d in json.loads(api.ListDevices()) if d["name"] == "Test Remote"]
check("listed", [(d["id"], d["kind"], d["bus"]) for d in dev], [("1209:0001:Test Remote", "remote", "usb")])
signals(); api.Learn(dev[0]["id"]); ev = read(vr, 1.5); s = signals()
check("learned code", "uint32 376" in s and dev[0]["id"] in s, True)
check("learning swallows the key", taps(ev), [])
api.SetMapping(dev[0]["id"], '{"376":"home"}'); ev = []
while p.poll() is None: ev += read(vr, .1)
check("mapped button", taps(ev + read(vr, .3)), ["home"])
check("mapping saved", json.load(open("/var/lib/tvos-system/input.json"))["mappings"], {"1209:0001:Test Remote": {"376": "home"}})
for bad in ('{"1":"nonsense"}', "[]"):
    try: api.SetMapping(dev[0]["id"], bad); check("bad mapping refused", 0, 1)
    except dbus.DBusException as e: check("bad mapping refused", e.get_dbus_name(), "org.tvos.Error.InvalidArgument")

# Infrared: teach a button on a NEC remote that the kernel has no keymap for.
ir = [d for d in json.loads(api.ListDevices()) if d["kind"] == "infrared"]
print("infrared:", ir)
lb = [d for d in ir if "oopback" in d["name"]]
if lb:
    lirc = [x for x in glob.glob("/dev/lirc*") if "rc-loopback" in os.path.realpath("/sys/class/lirc/" + os.path.basename(x))  or "rc-loopback" in open(os.path.realpath("/sys/class/lirc/" + os.path.basename(x) + "/device") + "/uevent").read()]
    print("lirc", lirc, open(glob.glob("/sys/class/rc/rc*/protocols")[0]).read())
    send = lambda code: subprocess.run(["ir-ctl", "-d", lirc[0], "-S", "nec:" + code], check=True)
    signals(); api.Learn(lb[0]["id"]); time.sleep(.2); send("0x0407"); s = signals()
    code = 0x40000000 | 0x0407
    check("infrared learn", f"uint32 {code}" in s, True)
    if f"uint32 {code}" not in s: print(s)
    api.SetMapping(lb[0]["id"], json.dumps({str(code): "up"})); read(vr, .3)
    send("0x0407"); check("infrared mapped", [(k, v) for k, v, _ in read(vr, .8)], [("up", 1), ("up", 0)])

# An air-mouse receiver as the kernel sees it: keyboard, mouse, media and power keys on one USB interface.
class AirMouse:
    DESC = bytes.fromhex("""
        0501 0906 a101 8501 0507 19e0 29e7 1500 2501 7501 9508 8102 1900 2977 2577 7508 9506 8100 c0
        0501 0902 a101 8502 0901 a100 0509 1901 2903 1500 2501 7501 9503 8102 7505 9501 8101
             0501 0930 0931 1581 257f 7508 9502 8106 c0 c0
        050c 0901 a101 8503 1500 26ff03 1900 2aff03 7510 9501 8100 c0
        0501 0980 a101 8504 1981 2983 1500 2501 7501 9503 8102 7505 9501 8101 c0""")
    def __init__(self):
        self.fd = os.open("/dev/uhid", os.O_RDWR)
        os.write(self.fd, struct.pack("<I128s64s64sHHIIII4096s", 11, b"XING WEI 2.4G USB", b"usb-test/input0", b"", len(self.DESC), 3, 0x1915, 0x1025, 1, 0, self.DESC))
    def report(self, *b): os.write(self.fd, struct.pack("<IH4096s", 12, len(b), bytes(b)))
    def key(self, usage): self.report(1, 0, usage, 0, 0, 0, 0, 0); time.sleep(.05); self.report(1, *[0] * 7); time.sleep(.05)
    def media(self, usage): self.report(3, usage & 255, usage >> 8); time.sleep(.05); self.report(3, 0, 0); time.sleep(.05)
    def system(self, bit): self.report(4, bit); time.sleep(.05); self.report(4, 0); time.sleep(.05)
if os.path.exists("/dev/uhid"):
    am = AirMouse(); time.sleep(1.5)
    listed = [d for d in json.loads(api.ListDevices()) if "XING" in d["name"]]
    check("air mouse is one device", [(d["name"], d["kind"]) for d in listed], [("XING WEI 2.4G USB", "keyboard")])
    read(vr, .1)
    for u in (0x223, 0x224, 0xE9, 0xCD, 0x221, 0x41): am.media(u)   # Home, Back, Volume Up, Play/Pause, Search, Menu Pick
    check("air mouse media keys", taps(read(vr, .4)), ["home", "back", "volup", "play", "search", "ok"])
    am.system(1); check("air mouse power key", taps(read(vr, .4)), ["power"])
    am.key(0x52); am.key(0x28); am.key(0x04); am.key(0x4A)
    check("air mouse arrows, OK and letters", taps(read(vr, .4)), ["up", "ok", "a", 102])
    api.SetKeymap("web"); am.media(0x224); check("air mouse Back in a web app", taps(read(vr, .4)), ["esc"]); api.SetKeymap("native")

# HDMI-CEC: /dev/tvcec plays the television, inputd owns the other end.
if os.path.exists("/dev/tvcec"):
    check("cec available", bool(dbus.Interface(obj, "org.freedesktop.DBus.Properties").Get("org.tvos.Input1", "CecAvailable")), True)
    tv = lambda *a: subprocess.run(["cec-ctl", "-d", "/dev/tvcec", *a], capture_output=True, text=True).stdout
    m = subprocess.Popen(["cec-ctl", "-d", "/dev/tvcec", "-M"], stdout=subprocess.PIPE, text=True); time.sleep(1)
    for on in (True, False):
        try: api.TvPower(on)
        except dbus.DBusException as e: print("TvPower", on, e)
    time.sleep(1.5); m.terminate(); s = m.stdout.read()
    check("tv on and off", ["IMAGE_VIEW_ON" in s, "ACTIVE_SOURCE" in s, "STANDBY" in s], [True, True, True])
    read(vr, .1); tv("--to", "4", "--user-control-pressed", "ui-cmd=up"); tv("--to", "4", "--user-control-released")
    check("tv remote over cec", taps(read(vr, 1)), ["up"])
    signals(); tv("--to", "4", "--standby"); time.sleep(.5); check("tv standby noticed", "TvStandby" in signals(), True)

p = remote(*["left:20"] * 40, opts=["--gap", "10"]); b = []
while p.poll() is None: b += read(vr, .05)
check("40 quick presses all arrive", len(taps(b)), 40)
check("daemon alive", daemon.poll(), None)
print("cpu seconds", sum(map(int, open(f"/proc/{daemon.pid}/stat").read().split()[13:15])) / 100, open(f"/proc/{daemon.pid}/status").read().split("VmRSS:")[1].split("\n")[0].strip())
print("FAILED:" if fails else "ALL PASSED", *fails); sys.exit(bool(fails))
