"""settingsd against a real session bus, sway (headless), PipeWire and swayidle, with BlueZ and logind mocked.
Usage, on the target distribution: session.py DIR_WITH_BINARIES. Needs python3-dbusmock."""
import json, os, re, signal, subprocess, sys, tempfile, time
import dbus

BIN, fails, procs = sys.argv[1], [], []
T = tempfile.mkdtemp(); os.chmod(T, 0o700)
os.environ.update(XDG_RUNTIME_DIR=T, TVOS_STATE_DIR=T + "/state", HOME=T, WLR_BACKENDS="headless", WLR_RENDERER="pixman", WLR_LIBINPUT_NO_DEVICES="1", GSETTINGS_BACKEND="memory")
os.makedirs(T + "/state")
def check(name, got, want=True):
    ok = got == want
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else f": got {got!r}, want {want!r}"), flush=True)
    if not ok: fails.append(name)
def wait(f, t=6):
    end = time.time() + t
    while True:
        try:
            if r := f(): return r
        except dbus.DBusException: pass
        if time.time() > end: return None
        time.sleep(.05)
def run(*a, log=None, **k):
    p = subprocess.Popen(a, stdout=open(f"{T}/{log or os.path.basename(a[0])}.log", "w"), stderr=subprocess.STDOUT, **k); procs.append(p); return p
def bus(kind):
    out = subprocess.run(["dbus-daemon", "--session", "--fork", "--print-address=1", "--print-pid=1"], capture_output=True, text=True).stdout.split()
    procs.append(int(out[1])); os.environ[f"DBUS_{kind}_BUS_ADDRESS"] = out[0]
bus("SESSION"); bus("SYSTEM")
SES, SYS = dbus.SessionBus(), dbus.SystemBus()
def api(n, b=None): return dbus.Interface((b or SES).get_object("org.tvos." + n, "/org/tvos/" + n), "org.tvos." + n)
def err(f, *a):
    try: f(*a); return None
    except dbus.DBusException as e: return e.get_dbus_name().split(".")[-1]
def monitor(which, *rules):
    f = open(f"{T}/mon-{which}.log", "w")
    p = subprocess.Popen(["dbus-monitor", "--" + which, *rules], stdout=f); procs.append(p)
    return lambda: open(f"{T}/mon-{which}.log").read()

try:
    run("python3", "-m", "dbusmock", "--system", "--template", "bluez5", log="bluez")
    run("python3", "-m", "dbusmock", "--system", "--template", "logind", log="logind")
    run("python3", "-m", "dbusmock", "--system", "org.tvos.Input1", "/org/tvos/Input1", "org.tvos.Input1", log="input")
    mock = lambda s, p: dbus.Interface(SYS.get_object(s, p), "org.freedesktop.DBus.Mock")
    wait(lambda: mock("org.tvos.Input1", "/org/tvos/Input1").AddMethods("org.tvos.Input1", [("TvPower", "b", "", ""), ("Configure", "s", "", "")]) or True)
    seen, sysseen = monitor("session"), monitor("system")
    open(T + "/sway.conf", "w").write("output HEADLESS-1 mode --custom 1280x720@60Hz\n")
    sway = run("sway", "-c", T + "/sway.conf")
    for p in ("pipewire", "pipewire-pulse", "wireplumber"): run(p)
    sd = run(BIN + "/tvos-settingsd")
    check("starts and owns its names", bool(wait(lambda: SES.name_has_owner("org.tvos.System1"))))
    S, P, A, D, B, W, N, X, Y = (api(n) for n in ("Settings1", "Profiles1", "Audio1", "Display1", "Bluetooth1", "Power1", "Network1", "Storage1", "System1"))

    # Settings and profiles
    S.Set("system.name", '"Den"'); check("setting", S.Get("system.name"), '"Den"')
    check("signal", bool(wait(lambda: "member=Changed" in seen() and '"\\"Den\\""' in seen() or '"Den"' in seen())))
    check("bad value refused", [err(S.Set, "audio.volume", "500"), err(S.Set, "nope", "1"), err(S.Set, "system.timezone", '"Mars/Base"')], ["InvalidArgument", "NotFound", "InvalidArgument"])
    S.Set("system.timezone", '"Europe/Paris"'); check("time zone link", wait(lambda: os.readlink(T + "/state/localtime").endswith("Europe/Paris")))
    check("time zones", "America/Vancouver" in json.loads(Y.Timezones()) and len(json.loads(Y.Timezones())) > 200)
    S.Set("audio.max_volume", "40"); A.SetVolume(dbus.UInt32(90)); check("loudest volume", bool(wait(lambda: S.Get("audio.volume") == "40")))
    S.Set("audio.quiet_from", str(time.gmtime().tm_hour)); S.Set("audio.quiet_until", str((time.gmtime().tm_hour + 3) % 24)); S.Set("audio.quiet_volume", "15"); S.Set("audio.quiet_hours", "true")
    check("quiet hours", bool(wait(lambda: S.Get("audio.volume") == "15"))); [S.Reset(k) for k in ("audio.quiet_hours", "audio.max_volume")]; A.SetVolume(dbus.UInt32(50))
    kid = P.Create('{"name":"Kid","kids":true,"allowed_apps":["youtube"]}')
    P.SetPin("default", "", "1234"); S.Set("accessibility.text_scale", "1.2")
    check("no pin in the list", [("pin" in str(p.keys()).replace("has_pin", ""), p["has_pin"]) for p in json.loads(P.List())], [(False, True), (False, False)])
    P.Activate(kid, ""); check("profile has its own settings", S.Get("accessibility.text_scale"), "1.0")
    check("child cannot change locks", [err(S.Set, "parental.require_pin_for_settings", "true"), err(P.Delete, kid), err(Y.FactoryReset, "erase"), err(P.Activate, "default", "0000")], ["Denied"] * 4)
    P.Activate("default", "1234"); check("back with pin", [str(SES.get_object("org.tvos.Profiles1", "/org/tvos/Profiles1").Get("org.tvos.Profiles1", "Active", dbus_interface="org.freedesktop.DBus.Properties")), S.Get("accessibility.text_scale")], ["default", "1.2"])
    P.Delete(kid); check("last adult stays", err(P.Delete, "default"), "Denied")

    # Display: 720p output gets the 1080p layout by scale
    sockets = [f for f in os.listdir(T) if f.startswith("sway-ipc")]
    msg = lambda *a: json.loads(subprocess.run(["swaymsg", "-s", f"{T}/{[f for f in os.listdir(T) if f.startswith('sway-ipc')][0]}", "-r", *a], capture_output=True, text=True).stdout or "null")
    o = wait(lambda: [x for x in json.loads(D.List()) if x["current"]["height"] == 720 and x["scale"] < .7]); check("720p is scaled", bool(o)); print("     ", o)

    # Audio on a null sink, as on a computer without a sound card
    def pactl(*a): return subprocess.run(["pactl", *a], capture_output=True, text=True).stdout
    wait(lambda: "PipeWire" in pactl("info"), 10)
    pactl("load-module", "module-null-sink", "sink_name=speakers", "sink_properties=device.description=Speakers"); time.sleep(1)
    out = json.loads(A.List()); print("     ", out); check("sink listed", [x["id"] for x in out], ["speakers"])
    A.SetDefault("speakers"); time.sleep(1); A.SetVolume(40); A.StepVolume(5); A.StepVolume(5)  # the second comes too soon to count
    check("volume reaches PipeWire", bool(wait(lambda: " 45%" in pactl("get-sink-volume", "speakers"))))
    for _ in range(12): A.StepVolume(5); time.sleep(.12)
    check("volume limit and saved setting", [wait(lambda: " 100%" in pactl("get-sink-volume", "speakers")), S.Get("audio.volume")], [True, "100"])
    A.ToggleMute(); check("mute", bool(wait(lambda: "yes" in pactl("get-sink-mute", "speakers"))))
    A.StepVolume(-5); check("lowering keeps mute", "yes" in pactl("get-sink-mute", "speakers")); A.StepVolume(5); check("raising unmutes", bool(wait(lambda: "no" in pactl("get-sink-mute", "speakers"))))
    S.Set("audio.volume", "30"); check("volume through settings", bool(wait(lambda: " 30%" in pactl("get-sink-volume", "speakers"))))

    # Bluetooth without an adapter, then with one plugged in
    check("no adapter", [json.loads(B.Status())["available"], json.loads(B.Devices()), err(B.SetScanning, True)], [False, [], "NotSupported"])
    bz = dbus.Interface(SYS.get_object("org.bluez", "/"), "org.bluez.Mock")
    bz.AddAdapter("hci0", "tv"); check("adapter noticed", bool(wait(lambda: '"available":true' in seen().replace("\\", ""))))
    bz.AddDevice("hci0", "11:22:33:44:55:66", "Couch Remote")
    d = wait(lambda: json.loads(B.Devices())); print("     ", d)
    B.SetScanning(True); check("scanning", bool(wait(lambda: json.loads(B.Status())["scanning"])))
    B.Pair("11:22:33:44:55:66")
    check("paired, trusted and connected", bool(wait(lambda: json.loads(B.Devices())[0]["paired"] and "member=Connect\n" in sysseen() and '"Trusted"' in sysseen())))
    bz.ConnectDevice("hci0", "11:22:33:44:55:66")  # the mock's Connect does not update the property
    check("connection shown", bool(wait(lambda: json.loads(B.Devices())[0]["connected"])))
    B.Disconnect("11:22:33:44:55:66"); check("disconnected", bool(wait(lambda: "member=Disconnect\n" in sysseen())))
    check("unknown device", err(B.Connect, "00:00:00:00:00:00"), "NotFound")

    # Automatic updates
    run("python3", "-m", "dbusmock", "--system", "org.tvos.Update1", "/org/tvos/Update1", "org.tvos.Update1", log="update")
    up = lambda state: json.dumps({"state": state, "available": "9.9"}); applied = lambda: sysseen().count("member=Apply\n")
    wait(lambda: mock("org.tvos.Update1", "/org/tvos/Update1").AddMethods("org.tvos.Update1", [("Status", "", "s", "ret = %r" % up("idle")), ("Apply", "", "", "")]) or True)
    found = lambda state: mock("org.tvos.Update1", "/org/tvos/Update1").EmitSignal("org.tvos.Update1", "StatusChanged", "s", [up(state)])
    S.Set("updates.automatic", "false"); found("idle"); time.sleep(2.5); check("update waits when not automatic", applied(), 0)
    S.Set("updates.automatic", "true"); check("update installs once allowed", bool(wait(lambda: applied() == 1)))
    found("downloading"); found("failed"); time.sleep(2.5); check("a failed update is left alone", applied(), 1)
    found("idle"); check("tries again after the next check", bool(wait(lambda: applied() == 2)))

    # Power
    check("network without NetworkManager", json.loads(N.Status())["state"], "offline")
    # Waking from sleep brings hundreds of signals at once, which once blocked the connection for good
    run("python3", "-m", "dbusmock", "--system", "--template", "networkmanager", log="nm"); nm = wait(lambda: mock("org.freedesktop.NetworkManager", "/org/freedesktop/NetworkManager") if SYS.name_has_owner("org.freedesktop.NetworkManager") else None)
    dev = nm.AddWiFiDevice("w0", "wlan0", 100)
    for i in range(25): nm.AddAccessPoint(dev, f"A{i}", f"Net {i}", f"00:23:F8:7E:12:{i:02X}", 2, 2425, 5400, 50, 0x100)
    burst = """import dbus, dbus.service
b = dbus.SystemBus(); m = dbus.Interface(b.get_object("org.freedesktop.NetworkManager", "/org/freedesktop/NetworkManager"), "org.freedesktop.DBus.Mock")
for i in range(40000): m.EmitSignal("x.y", "Z", "s", dbus.Array(["a"], signature="v"), ignore_reply=True)
m.EmitSignal("x.y", "Z", "s", dbus.Array(["a"], signature="v"))"""
    t = time.time(); r = subprocess.run(["python3", "-c", burst], capture_output=True, text=True).stderr; print(f"      burst took {time.time() - t:.1f} s", r)
    def answer():
        try: return len(json.loads(N.Networks(timeout=8)))
        except dbus.DBusException as e: return e.get_dbus_name()
    check("still answers after a burst of signals", answer(), 25)
    c = W.Inhibit("test", "playing"); W.Release(c)
    S.Set("power.cec_control", "false"); check("cec setting forwarded", bool(wait(lambda: '{"cec":false}' in sysseen().replace("\\", "")))); S.Set("power.cec_control", "true")
    W.Sleep(); s = wait(lambda: "member=Suspend" in sysseen()); check("suspends, TV off first", [bool(s), "member=TvPower" in sysseen().split("member=Suspend")[0]], [True, True])
    mock("org.freedesktop.login1", "/org/freedesktop/login1").EmitSignal("org.freedesktop.login1.Manager", "PrepareForSleep", "b", [False])
    check("TV on after waking", bool(wait(lambda: "boolean true" in sysseen().split("member=PrepareForSleep")[-1])))
    W.PowerOff(); W.Restart(); check("power off and restart", bool(wait(lambda: "member=PowerOff" in sysseen() and "member=Reboot" in sysseen())))
    timer = lambda: int(dbus.Interface(W.proxy_object, "org.freedesktop.DBus.Properties").Get("org.tvos.Power1", "SleepTimer"))
    check("a video's end means nothing by itself", bool(W.VideoEnded()), False); slept = sysseen().count("member=Suspend\n")
    W.SleepAfterVideo(True); check("waiting for the video", timer(), -1); W.SetSleepTimer(30); check("the timer replaces it", (timer(), bool(W.VideoEnded())), (30, False))
    W.SleepAfterVideo(True); check("the video ends", (bool(W.VideoEnded()), timer(), bool(W.VideoEnded())), (True, 0, False))
    check("then the TV sleeps", bool(wait(lambda: sysseen().count("member=Suspend\n") == slept + 1, 8)))
    print("     ", json.loads(Y.Info())); print("     ", json.loads(X.Usage()), json.loads(X.Drives()))

    # A compositor restart must be survived and the scale applied again
    sway.kill(); sway.wait(); [os.unlink(f"{T}/{f}") for f in os.listdir(T) if f.startswith("sway-ipc")]
    sway = run("sway", "-c", T + "/sway.conf"); check("survives a compositor restart", bool(wait(lambda: [x for x in json.loads(D.List()) if x["scale"] < .7], 10)))

    # Persistence and quick clean stop
    sd.send_signal(signal.SIGTERM); check("stops cleanly", sd.wait(3), 0)
    v = json.load(open(T + "/state/settings.json")); check("saved", [v["system.name"], v["audio.volume"], v["default/accessibility.text_scale"]], ["Den", 30, 1.2])
    sd = run(BIN + "/tvos-settingsd", log="settingsd2"); wait(lambda: SES.name_has_owner("org.tvos.System1"))
    check("volume restored after restart", [api("Settings1").Get("audio.volume"), bool(wait(lambda: " 30%" in pactl("get-sink-volume", "speakers")))], ["30", True])
    print("     ", re.search(r"VmRSS:\s*(.*)", open(f"/proc/{sd.pid}/status").read())[1])
finally:
    for p in reversed(procs):
        try: os.kill(p if isinstance(p, int) else p.pid, 9)
        except OSError: pass
    for f in ("tvos-settingsd.log", "settingsd2.log") + (("sway.log", "bluez.log") if fails else ()):
        if os.path.exists(f"{T}/{f}"): print(f"--- {f}\n" + open(f"{T}/{f}").read()[-2500:])
print("FAILED: " + ", ".join(fails) if fails else "ALL PASSED"); sys.exit(bool(fails))
