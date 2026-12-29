"""Runs the shell with mock services under a headless sway, and drives it with real key events.

Needs sway, grim, wtype and python3-gi. Environment: SHELL_BIN, MODE (1920x1080), SCALE (1), OUT (directory)."""
import atexit, json, os, shutil, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
KEYS = dict(up="Up", down="Down", left="Left", right="Right", ok="Return", back="XF86Back", menu="Menu", esc="Escape", bksp="BackSpace")

class Tv:
    def __init__(self, mock=(), mode=None, scale=None, env=None):
        self.out = os.environ.get("OUT", "/tmp/shots"); os.makedirs(self.out, exist_ok=True)
        self.dir = tempfile.mkdtemp(prefix="tvshell"); os.chmod(self.dir, 0o700)
        self.env = dict(os.environ, XDG_RUNTIME_DIR=self.dir, WLR_BACKENDS="headless", WLR_RENDERER="pixman", WLR_LIBINPUT_NO_DEVICES="1",
                        LIBGL_ALWAYS_SOFTWARE="1", QT_QPA_PLATFORM="wayland", QT_FORCE_STDERR_LOGGING="1", **(env or {}))
        self.procs = []
        atexit.register(self.close)
        self.env["DBUS_SESSION_BUS_ADDRESS"] = f"unix:path={self.dir}/bus"
        self.spawn(["dbus-daemon", "--session", "--nofork", f"--address=unix:path={self.dir}/bus"], "dbus.log")
        self.wait(lambda: os.path.exists(f"{self.dir}/bus"))
        mode = mode or os.environ.get("MODE", "1920x1080"); scale = scale or os.environ.get("SCALE", "1")
        with open(f"{self.dir}/sway.conf", "w") as f:
            f.write(f"output * mode {mode} scale {scale}\noutput * bg #000000 solid_color\ndefault_border none\nseat * hide_cursor 1000\nxwayland disable\n"
                    'for_window [app_id="tvos-shell"] fullscreen enable\n')
        self.spawn(["sway", "-c", f"{self.dir}/sway.conf"], "sway.log")
        self.wait(lambda: any(n.startswith("wayland-") and not n.endswith("lock") for n in os.listdir(self.dir)))
        self.env["WAYLAND_DISPLAY"] = next(n for n in sorted(os.listdir(self.dir)) if n.startswith("wayland-") and not n.endswith("lock"))
        # Holds a keyboard on the seat. Without one, windows lose the focus between two key presses.
        self.spawn(["wtype", "-s", "3600000"], "wtype.log")
        self.mock = self.spawn([sys.executable, f"{HERE}/mock_services.py", *mock], "mock.log")
        self.wait(lambda: self.bus("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus.NameHasOwner", "org.tvos.Mock1") == "(true,)")
        self.start_shell()

    def start_shell(self):
        self.shell = self.spawn([os.environ.get("SHELL_BIN", "/build/shell/tvos-shell")], "shell.log")
        self.wait(lambda: self.bus("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus.NameHasOwner", "org.tvos.Shell1") == "(true,)")
        time.sleep(2.0)
    def spawn(self, cmd, log):
        p = subprocess.Popen(cmd, env=self.env, stdout=open(f"{self.dir}/{log}", "a"), stderr=subprocess.STDOUT); self.procs.append(p); return p
    def wait(self, f, timeout=15, what="condition"):
        end = time.time() + timeout
        while time.time() < end:
            try:
                if f(): return True
            except Exception: pass
            if getattr(self, "shell", None) and self.shell.poll() is not None: break
            time.sleep(0.05)
        raise AssertionError(f"timed out waiting for {what}\n" + self.log("shell.log")[-2000:] + self.log("sway.log")[-1500:])
    def log(self, name):
        try: return open(f"{self.dir}/{name}").read()
        except FileNotFoundError: return ""
    def bus(self, name, path, method, *args):
        return subprocess.run(["gdbus", "call", "--session", "-d", name, "-o", path, "-m", method, "--", *args], env=self.env, capture_output=True, text=True).stdout.strip()
    def shell1(self, method, *args): return self.bus("org.tvos.Shell1", "/org/tvos/Shell1", "org.tvos.Shell1." + method, *args)
    def overlay(self):
        return self.bus("org.tvos.Shell1", "/org/tvos/Shell1", "org.freedesktop.DBus.Properties.Get", "org.tvos.Shell1", "Overlay").split("'")[1]
    def emit(self, service, signal, *args): self.bus("org.tvos.Mock1", "/org/tvos/Mock1", "org.tvos.Mock1.Emit", service, signal, json.dumps(args))
    def set(self, key, value): self.bus("org.tvos.Mock1", "/org/tvos/Mock1", "org.tvos.Mock1.Set", key, json.dumps(value))
    def calls(self, service=None, method=None):
        out = [json.loads(l) for l in self.log("mock.log").splitlines() if l.startswith("[")]
        return [c for c in out if (not service or c[0] == service) and (not method or c[1] == method)]
    def keys(self, names, pause=0.12):
        for n in names.split():
            subprocess.run(["wtype", "-k", KEYS.get(n, n)], env=self.env, check=True); time.sleep(pause)
    def type(self, text): subprocess.run(["wtype", text], env=self.env, check=True)
    def shot(self, name, settle=0.9):
        time.sleep(settle); subprocess.run(["grim", f"{self.out}/{name}.png"], env=self.env, check=True)
    def warnings(self): return [l for l in self.log("shell.log").splitlines() if l.strip() and "propagateSizeHints" not in l]
    def close(self):
        for p in reversed(self.procs):
            if p.poll() is None: p.terminate()
        for p in self.procs:
            try: p.wait(5)
            except subprocess.TimeoutExpired: p.kill()
        shutil.rmtree(self.dir, ignore_errors=True)
