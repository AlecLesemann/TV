#!/usr/bin/env python3
"""End-to-end test of appd with real systemd, sway and Chromium. Run as the tv user after setup.sh.

usage: e2e.py [-k NAME] [--shots DIR]
"""
import argparse, functools, http.server, json, os, pathlib, re, shutil, subprocess, sys, threading, time

ap = argparse.ArgumentParser()
ap.add_argument("-k", default="")
ap.add_argument("--shots")
ap.add_argument("-x", action="store_true", help="stop at the first failure")
args = ap.parse_args()

RUN = os.environ["XDG_RUNTIME_DIR"]
STATE = pathlib.Path("/var/lib/tvos")
DATA = pathlib.Path("/var/tmp/tvos-data")
CHROME = pathlib.Path("/var/tmp/chrome")
SITE = "http://127.0.0.1:8099"
log = []


class Handler(http.server.SimpleHTTPRequestHandler):
    def do_POST(self):
        log.append(self.rfile.read(int(self.headers["Content-Length"])).decode())
        self.send_response(204)
        self.end_headers()

    def log_message(self, *a):
        pass


def sh(*cmd, check=True, **kw):
    r = subprocess.run(cmd, capture_output=True, text=True, **kw)
    if check and r.returncode:
        raise RuntimeError(f"{cmd}: {r.stderr.strip() or r.stdout.strip()}")
    return r.stdout.strip()


def call(method, *a, sig=""):
    out = sh("busctl", "--user", "--json=short", "call", "org.tvos.Apps1", "/org/tvos/Apps1", "org.tvos.Apps1", method, *([sig] if sig else []), *a)
    data = json.loads(out)["data"] if out else []
    return json.loads(data[0]) if data else None


def profiles(method, *a, sig=""):
    out = json.loads(sh("busctl", "--user", "--json=short", "call", "org.tvos.Profiles1", "/org/tvos/Profiles1", "org.tvos.Profiles1", method, *([sig] if sig else []), *a) or "{}")
    return out.get("data", [None])[0]


def launch(id, options="{}"):
    call("Launch", id, options, sig="ss")


def refused(what, f, *a):
    try:
        f(*a)
    except RuntimeError as e:
        assert what.lower() in str(e).lower(), e
        return
    raise AssertionError(f"expected a refusal: {what}")


def get(id):
    return call("Get", id, sig="s")


def swaymsg(*a):
    return json.loads(sh("swaymsg", "-r", *a))


def workspace():
    return next(w["name"] for w in swaymsg("-t", "get_workspaces") if w["focused"])


def foreground():
    return json.loads(sh("busctl", "--user", "--json=short", "get-property", "org.tvos.Apps1", "/org/tvos/Apps1", "org.tvos.Apps1", "Foreground"))["data"]


def wait(what, f, timeout=10):
    end = time.time() + timeout
    while time.time() < end:
        try:
            v = f()
        except (StopIteration, RuntimeError, KeyError):
            v = None
        if v:
            return v
        time.sleep(0.1)
    raise AssertionError(f"timed out: {what}; last page events: {log[-8:]}")


def key(*names, gap=0.15):
    # One process for the whole sequence: a new virtual keyboard needs a moment before clients accept its keys.
    ms = str(int(gap * 1000))
    sh("wtype", "-s", "200", *[x for n in names for x in ("-k", n, "-s", ms)])


def seen(text, timeout=10):
    """Waits for a page event and forgets everything up to it."""
    wait(f"page event {text!r}", lambda: any(text in l for l in log), timeout)
    i = next(i for i, l in enumerate(log) if text in l)
    del log[: i + 1]


def shot(name):
    if args.shots:
        time.sleep(0.4)
        sh("grim", f"{args.shots}/{name}.png")


def unit_property(id, name):
    return sh("systemctl", "--user", "show", "-P", name, f"app-{id}.service")


def progress(id, since):
    return [l for l in monitor_lines()[since:] if "InstallProgress" in l and id in l]


def monitor_lines():
    return pathlib.Path("/var/tmp/monitor.log").read_text().splitlines()


def signal(name, *parts, since=0, timeout=20):
    return wait(f"signal {name} {parts}", lambda: next((l for l in monitor_lines()[since:] if name in l and all(p in l for p in parts)), None), timeout)


def open_app(id, options="{}", page="index.html"):
    log.clear()
    launch(id, options)
    wait(f"{id} in front", lambda: workspace() == f"app:{id}" and foreground() == id, 12)
    seen(page if " " in page else f"{page} loaded", 10)
    time.sleep(1)


def close(id):
    call("Close", id, sig="s")
    wait(f"{id} stopped", lambda: get(id)["state"] == "stopped")


# ---- set-up ----

def start_services():
    sh("systemctl", "--user", "stop", "t-appd", "t-sway", "t-monitor", "t-settingsd", check=False)
    for u in sh("systemctl", "--user", "list-units", "--plain", "--no-legend", "app-*", check=False).splitlines():
        sh("systemctl", "--user", "stop", u.split()[0], check=False)
    sh("systemctl", "--user", "reset-failed", check=False)
    for d in [DATA, *STATE.iterdir()]:
        if d.is_dir() and not d.is_symlink():
            shutil.rmtree(d, ignore_errors=True)
        elif d.exists():
            d.unlink()
    pathlib.Path("/var/tmp/sway.conf").write_text(
        "output HEADLESS-1 resolution 1920x1080\ndefault_border none\nfocus_on_window_activation none\nworkspace home\n"
        "bindsym XF86HomePage exec busctl --user call org.tvos.Apps1 /org/tvos/Apps1 org.tvos.Apps1 GoHome\n")
    web = dict(kind="web", category="video", url=SITE + "/index.html", keymap="web", preinstalled=True)
    manifests = {
        "site": dict(web, name="Test Site", description="A page for tests", search_url=SITE + "/done.html?q={query}"),
        "form": dict(web, name="Form", icon="i.svg", banner="b.svg", logo={"color": "#010203", "sources": [{"url": SITE + "/missing.png"}, {"url": SITE + "/index.html"}, {"url": SITE + "/logo.svg"}]}, url=SITE + "/form.html"),
        "video": dict(web, name="Video", url=SITE + "/player.html"),
        "codecs": dict(web, name="Codecs", url="http://codecs.localhost:8099/codecs.html"),
        "spa": dict(web, name="Spa", url="http://spa.localhost:8099/spa.html"),
        "frame": dict(web, name="Frame", url=SITE + "/frame.html"),
        "tunes": dict(web, name="Tunes", category="music"),
        "extra": dict(web, name="Extra", preinstalled=False),
        "offline": dict(web, name="Offline", url="https://nothing.invalid/"),
        "crasher": dict(name="Crasher", kind="native", category="tools", exec=["/bin/sh", "-c", "sleep 1; exit 3"]),
        "silent": dict(name="Silent", kind="native", category="tools", exec=["/bin/sh", "-c", "sleep 1000"]),
        "missing": dict(name="Missing", kind="native", category="tools", exec=["/nonexistent"]),
        "flat": dict(name="Flat", kind="flatpak", category="tools", ref="org.tvos.TestApp"),
        "chrome": dict(name="Google Chrome", kind="runtime", category="system"),
        "broken": dict(name="Broken", kind="web", category="video", url="file:///etc/passwd"),
    }
    for id, m in manifests.items():
        d = DATA / "apps" / id
        d.mkdir(parents=True)
        (d / "manifest.json").write_text(json.dumps(dict(m, id=id)))
    run = ["systemd-run", "--user", "--quiet", "--collect"]
    env = {"TVOS_DATA_DIR": DATA, "SWAYSOCK": f"{RUN}/t-sway.sock", "WAYLAND_DISPLAY": "wayland-1",
           "TVOS_CHROME_REPO": f"file://{CHROME}/repo", "TVOS_CHROME_KEY": f"{CHROME}/key.gpg", "TVOS_OPEN_TIMEOUT": "8", "TVOS_FLATPAK_REMOTE": "/var/tmp/fp/test.flatpakrepo", "TVOS_BROWSER_FLAGS": "--disable-gpu"}
    for f in pathlib.Path(RUN).glob("wayland-*"):
        f.unlink()
    sh(*run, "--unit=t-sway", "-EWLR_BACKENDS=headless", "-EWLR_RENDERER=pixman", "-EWLR_LIBINPUT_NO_DEVICES=1", f"-ESWAYSOCK={RUN}/t-sway.sock", "sway", "-c", "/var/tmp/sway.conf")
    os.environ.update(SWAYSOCK=f"{RUN}/t-sway.sock", WAYLAND_DISPLAY="wayland-1")
    wait("sway", lambda: workspace() == "home")
    pathlib.Path("/var/tmp/monitor.log").write_text("")
    sh(*run, "--unit=t-monitor", "-pStandardOutput=append:/var/tmp/monitor.log", "busctl", "--user", "--json=short", "--match=type=signal,interface=org.tvos.Apps1", "monitor")
    sh(*run, "--unit=t-settingsd", f"-ETVOS_DATA_DIR=/usr/share/tvos", "/usr/libexec/tvos/tvos-settingsd")
    wait("settingsd", lambda: profiles("List"))
    sh(*run, "--unit=t-appd", "-pRestart=always", *[f"-E{k}={v}" for k, v in env.items()], "/usr/libexec/tvos/tvos-appd")
    wait("appd", lambda: call("List"))


# ---- tests, in order ----

def test_catalogue():
    apps = {a["id"]: a for a in call("List")}
    assert "broken" not in apps and len(apps) == 14, sorted(apps)
    assert apps["site"]["installed"] and not apps["extra"]["installed"] and apps["site"]["needs"] == "chrome"
    refused("no app", get, "../etc")
    refused("needs Google Chrome", launch, "site")
    refused("not installed", launch, "extra")
    refused("JSON", launch, "site", "nope")


def test_chrome_install():

    since = len(monitor_lines())
    call("Install", "chrome", sig="s")
    refused("busy", lambda: call("Install", "chrome", sig="s"))
    signal("InstallProgress", '"chrome",100', since=since, timeout=90)
    steps = [json.loads(l)["payload"]["data"][1] for l in progress("chrome", since)]
    assert steps == sorted(steps) and len(steps) > 4, steps
    a = get("chrome")
    assert a["installed"] and "needs" not in get("site")
    assert os.readlink(STATE / "runtimes/chrome") == "chrome-1.0.0.2-1"


def chrome_install(**env):
    r = subprocess.run(["/usr/libexec/tvos/chrome-install"], capture_output=True, text=True,
                       env=os.environ | {"TVOS_CHROME_REPO": f"file://{CHROME}/repo", "TVOS_CHROME_KEY": f"{CHROME}/key.gpg"} | env)
    return r.returncode, r.stderr


def test_chrome_install_rejects_tampering():
    bad = pathlib.Path("/var/tmp/badrepo")
    shutil.rmtree(bad, ignore_errors=True)
    shutil.copytree(CHROME / "repo/dists", bad / "dists")
    dest = "/var/tmp/badruntimes"
    shutil.rmtree(dest, ignore_errors=True)
    def attempt(why):
        code, err = chrome_install(TVOS_CHROME_REPO=f"file://{bad}", TVOS_RUNTIMES=dest)
        assert code and why in err, (code, err)
        assert not os.path.lexists(f"{dest}/chrome")
    inrelease, packages = bad / "dists/stable/InRelease", bad / "dists/stable/main/binary-amd64/Packages"
    text = inrelease.read_text()
    inrelease.write_text(text.replace("Suite: stable", "Suite: other"))
    attempt("signature")
    inrelease.write_text(text)
    p = packages.read_text()
    packages.write_text(p.replace("chrome_1.0.0.2", "chrome_6.6.6.6"))
    attempt("damaged")
    packages.write_text(p)
    (bad / "pool").mkdir()
    real = next((CHROME / "repo/pool").glob("*2-1.deb"))
    with open(real, "rb") as f, open(bad / "pool" / real.name, "wb") as g:
        g.write(b"x" + f.read(1000000)[1:])
    attempt("damaged")


def test_launch_and_sandbox():
    open_app("site")
    signal("StateChanged", '"site","starting"')
    signal("StateChanged", '"site","running"')
    signal("ForegroundChanged", '"site"')
    shot("site")
    windows = [n for n in nodes(swaymsg("-t", "get_tree")) if n.get("pid")]
    assert any(n["fullscreen_mode"] == 1 and n["rect"]["width"] == 1920 for n in windows), windows
    # What the browser can see of the TV.
    pid = sh("sh", "-c", "pgrep -f 'chrome.*--user-data-dir' | head -1")
    top = f"/proc/{pid}/root"
    assert os.path.isdir(f"{top}/usr") and not os.path.exists(f"{top}/home"), os.listdir(top)
    assert os.listdir(f"{top}/var/lib/tvos") == ["profiles", "runtimes"] or set(os.listdir(f"{top}/var/lib/tvos")) == {"profiles", "runtimes"}
    assert os.listdir(f"{top}/var/lib/tvos/profiles/{active()}/apps") == ["site"]
    assert set(os.listdir(f"{top}{RUN}")) <= {"wayland-0", "pipewire-0", "pulse", "dconf"}
    status = pathlib.Path(f"/proc/{pid}/status").read_text()
    assert re.search(r"CapEff:\s+0+\n", status) and re.search(r"NoNewPrivs:\s+1", status), status


def nodes(n):
    yield n
    for k in ("nodes", "floating_nodes"):
        for c in n.get(k, []):
            yield from nodes(c)


def test_browser_sandbox():
    # The renderer must have a seccomp filter: proof that the browser's own sandbox still works inside ours.
    out = sh("sh", "-c", "for p in $(pgrep -f 'type=renderer'); do grep Seccomp: /proc/$p/status; done")
    assert "Seccomp:\t2" in out, out


def test_focus_navigation():
    if get("site")["state"] != "running":
        open_app("site")
    log.clear()
    key("Down")
    key("Right", "Right", "Return")
    wait("a tile was clicked", lambda: any("click t" in l for l in log))
    log.clear()
    key(*["Down"] * 4, "Return")
    wait("scrolled down", lambda: any(re.search(r"click t[56]_", l) for l in log))
    log.clear()
    key(*["Right"] * 9, "Return")
    wait("row scrolled", lambda: any(re.search(r"click t\d_1[0-2]", l) for l in log))
    shot("focus")


def test_home_freeze_resume():
    key("XF86HomePage")
    wait("home", lambda: workspace() == "home" and foreground() == "")
    wait("frozen", lambda: unit_property("site", "FreezerState") == "frozen")
    assert get("site")["state"] == "running"
    launch("site")
    wait("back in front", lambda: foreground() == "site")
    wait("thawed", lambda: unit_property("site", "FreezerState") == "running")
    log.clear()
    key("Left")
    seen("focus")


def test_sign_in_survives_closing():
    # Chrome saves cookies only every 30 seconds or when it quits properly.
    def freeze():
        key("XF86HomePage")
        wait("frozen", lambda: unit_property("site", "FreezerState") == "frozen")

    if get("site")["state"] != "stopped":
        close("site")
    for n, freeze_first in enumerate([False, True, False]):
        open_app("site", json.dumps({"url": f"{SITE}/cookie.html?{n + 1}"}), f"cookie {n} ")
        if freeze_first:
            freeze()
        started = time.time()
        close("site")
        assert time.time() - started < 4, "slow to close"
    open_app("site")


def test_back_leaves_app():
    log.clear()
    open_app("site", json.dumps({"url": SITE + "/done.html?q=hi"}), page="done.html")
    key("Escape")
    wait("left the app", lambda: get("site")["state"] == "stopped" and workspace() == "home")
    refused("does not belong", launch, "site", json.dumps({"url": "https://evil.example/"}))


def test_form_keyboard():
    open_app("form", page="form.html")
    log.clear()
    key("Return")  # opens the keyboard on q
    time.sleep(0.3)
    shot("keyboard")
    key("Return", "Right", "Return")
    seen("input email=qw")
    key("Down", "Down", "Down", "Right", "Right", "Return")
    wait("chip", lambda: any("input email=qw" in l and len(l.split("=")[1]) > 2 for l in log))
    key("Escape", "Down", "Return", "Return", "Escape")
    seen("input pw=q")
    key("Down", "Return", gap=0.3)
    shot("list")
    key("Down", "Return", gap=0.3)
    seen("input sel=two")
    key("Down", "Return")
    seen("s=two")
    close("form")


def test_real_keyboard():
    open_app("form", page="form.html")
    sh("wtype", "-s", "300", "-d", "40", "me@example.com")
    seen("input email=me@example.com")
    close("form")


def test_player():
    open_app("video", page="player.html")
    log.clear()
    key("Return")
    seen("pause")
    key("Return")
    seen("play")
    key("Right")
    seen("seeked")
    key("Down", gap=0.6)
    shot("player-controls")
    key("Left", "Return")
    seen("click cc")
    key("Right", "Return")
    seen("fullscreen")
    time.sleep(5.5)
    shot("fullscreen")
    key("Escape", gap=0.5)
    seen("left fullscreen")
    close("video")


def test_frames():
    open_app("frame", page="frame.html")
    log.clear()
    key("Down", gap=0.5)
    key("Return")
    seen("click in1")
    key("Down", "Return")
    seen("click in2")
    key("Down", gap=0.5)
    key("Return")
    seen("index.html loaded")
    close("frame")


def test_pointer():
    open_app("site")
    log.clear()
    key("Menu", gap=0.5)
    shot("pointer")
    key("Down", "Down", "Return")
    key("Escape")  # leaves pointer mode, not the app
    time.sleep(0.5)
    assert get("site")["state"] == "running"
    close("site")


def test_offline_page():
    launch("offline")
    wait("open", lambda: foreground() == "offline", 12)
    wait("our page", lambda: any("Can't connect" in (n.get("name") or "") for n in nodes(swaymsg("-t", "get_tree"))), 20)
    shot("offline")
    key("Right", "Return")
    wait("closed", lambda: get("offline")["state"] == "stopped" and workspace() == "home")


def test_browser_crash():
    open_app("site")
    since = len(monitor_lines())
    sh("systemctl", "--user", "kill", "--signal=SEGV", "app-site.service")
    signal("StateChanged", '"site","crashed"', since=since)
    wait("home", lambda: workspace() == "home")
    assert get("site")["state"] == "crashed"
    open_app("site")  # and it opens again


def test_page_crash():
    if get("site")["state"] != "running":
        open_app("site")
    log.clear()
    sh("sh", "-c", "kill -9 $(pgrep -f 'type=renderer' | while read p; do grep -q extension-process /proc/$p/cmdline || echo $p; done)")
    seen("index.html loaded", 25)
    close("site")


def test_native_failures():
    since = len(monitor_lines())
    launch("crasher")
    signal("StateChanged", '"crasher","crashed"', "exit status 3", since=since)
    try:
        launch("missing")
    except RuntimeError:
        pass
    signal("StateChanged", '"missing","crashed"', since=since)
    launch("silent")
    signal("StateChanged", '"silent","crashed","it did not open', since=since, timeout=15)
    assert unit_property("silent", "ActiveState") == "inactive"


def test_music_keeps_playing_and_limits():
    open_app("tunes")
    call("GoHome")
    wait("home", lambda: foreground() == "")
    time.sleep(1)
    assert unit_property("tunes", "FreezerState") == "running"
    close("tunes")


def test_appd_restart():
    open_app("site")
    sh("systemctl", "--user", "kill", "--signal=KILL", "t-appd")
    wait("appd again", lambda: get("site")["state"] == "running" and foreground() == "site")
    close("site")
    assert workspace() == "home"


def test_install_uninstall():
    since = len(monitor_lines())
    call("Install", "extra", sig="s")
    signal("InstallProgress", '"extra",100', since=since)
    open_app("extra")
    data = STATE / "profiles" / active() / "apps/extra"
    assert data.is_dir()
    since = len(monitor_lines())
    call("Uninstall", "extra", sig="s")
    signal("InstallProgress", '"extra",100', since=since)
    assert not data.exists() and not get("extra")["installed"]
    refused("cannot be removed", lambda: call("Uninstall", "crasher", sig="s"))


def test_return_to_opener():
    open_app("tunes")
    open_app("site")
    log.clear()
    key("Escape")
    wait("back in the opener", lambda: get("site")["state"] == "stopped" and foreground() == "tunes")
    close("tunes")
    assert workspace() == "home"


def test_logo_download():
    a = wait("logo", lambda: (lambda a: a if "/logos/form-" in a.get("icon_path", "") else None)(get("form")))
    assert a["color"] == "#010203" and "banner_path" not in a and pathlib.Path(a["icon_path"]).read_text().startswith("<svg")


def test_codecs():
    # This machine decodes nothing in hardware and has a 1080p screen, so the page loads again with light codecs.
    open_app("codecs", page="codecs vp9=")
    wait("light codecs", lambda: any("vp9=false short=false av1=false vp8=true" in l for l in log))
    close("codecs")


def test_flatpak():
    since = len(monitor_lines())
    call("Install", "flat", sig="s")
    signal("InstallProgress", '"flat",100', since=since, timeout=30)
    assert get("flat")["installed"]
    steps = [json.loads(l)["payload"]["data"][1] for l in progress("flat", since)]
    assert len(set(steps)) > 4, steps  # start, contact, download, at least one from flatpak itself, done
    launch("flat")
    ran = STATE / "profiles" / active() / "apps/flat/.var/app/org.tvos.TestApp"
    wait("it ran in its own home", lambda: (ran / "data/ran").exists())
    call("Close", "flat", sig="s")
    wait("stopped", lambda: get("flat")["state"] == "stopped")
    assert not sh("pgrep", "-f", "/app/bin/run", check=False)
    call("Uninstall", "flat", sig="s")
    wait("removed", lambda: not get("flat")["installed"] and not get("flat")["installing"])
    assert not (STATE / "profiles" / active() / "apps/flat").exists()


def active():
    return json.loads(sh("busctl", "--user", "--json=short", "get-property", "org.tvos.Profiles1", "/org/tvos/Profiles1", "org.tvos.Profiles1", "Active"))["data"]


def test_profiles():
    first = active()
    open_app("site")
    kid = profiles("Create", json.dumps({"name": "Kid", "kids": True}), sig="s")
    profiles("Update", kid, json.dumps({"allowed_apps": ["tunes"]}), sig="ss")
    profiles("Activate", kid, "", sig="ss")
    wait("the first person's app closed", lambda: get("site")["state"] == "stopped" and workspace() == "home")
    refused("not allowed", launch, "site")
    assert get("site")["allowed"] is False and call("Search", "test site", "5", sig="su") == []
    open_app("tunes")
    assert (STATE / "profiles" / kid / "apps/tunes/chrome").is_dir()
    profiles("Activate", first, "", sig="ss")
    wait("the child's app closed", lambda: get("tunes")["state"] == "stopped")
    launch("site")
    wait("allowed again", lambda: foreground() == "site")
    close("site")


def test_4k():
    sh("swaymsg", "output HEADLESS-1 mode --custom 3840x2160 scale 2")
    try:
        log.clear()
        launch("site")
        wait("four times the pixels", lambda: any("ratio" in l for l in log))
        time.sleep(1)
        shot("4k")
        close("site")
    finally:
        sh("swaymsg", "output HEADLESS-1 mode --custom 1920x1080 scale 1")


def test_single_page_site():
    log.clear()
    launch("spa")
    seen("dark true", 15)
    time.sleep(3)
    assert any("spacing 3px" in l for l in log), "the layout for this site is missing"
    # From card1, not from the logo, although the cards appeared later. (Without a keyboard no focus event tells us.)
    key("Right", "Return")
    seen("focus card2")
    seen("fullscreen")
    assert not any("hovered" in l for l in log)
    time.sleep(1)
    log.clear()
    key("Escape", gap=0.5)
    key("Escape")
    time.sleep(3)
    key("Right")
    seen("focus card3")  # from card2, where the user was, not from the same link in the top row
    key("Left", "Up")
    seen("focus side")
    assert not any("hovered" in l for l in log)
    log.clear()
    launch("spa", json.dumps({"url": "http://spa.localhost:8099/spa.html?empty"}))
    seen("dark true", 15)
    time.sleep(3)
    key("Right")
    seen("focus twin")  # from the button beside it, which stands in while there are no cards
    close("spa")


def test_search():
    r = call("Search", "test", "5", sig="su")
    assert r[0]["id"] == "site" and r[0]["action"] == {"app": "site", "options": {}}, r
    r = call("Search", "a b&c", "5", sig="su")
    assert r[0]["action"]["options"]["url"].endswith("q=a%20b%26c"), r


def main():
    if args.shots:
        os.makedirs(args.shots, exist_ok=True)
    server = http.server.ThreadingHTTPServer(("0.0.0.0", 8099), functools.partial(Handler, directory="/var/tmp/site"))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    start_services()
    failed = 0
    if args.k:
        chrome_install()
        sh("systemctl", "--user", "restart", "t-appd")
        wait("appd", lambda: call("List"))
    for name, f in [(n, f) for n, f in globals().items() if n.startswith("test_") and args.k in n]:
        t = time.time()
        try:
            f()
            print(f"ok    {name[5:]} ({time.time() - t:.1f}s)", flush=True)
        except Exception as e:
            failed += 1
            print(f"FAIL  {name[5:]}: {type(e).__name__}: {e}", flush=True)
            shot(f"fail-{name[5:]}")
            if args.x:
                break
            for u in ("site", "form", "video", "frame", "tunes", "offline", "extra", "spa"):
                sh("systemctl", "--user", "stop", f"app-{u}", check=False)
            time.sleep(1)
    sh("systemctl", "--user", "stop", "t-appd", "t-monitor", "t-settingsd", "t-sway", check=False)
    return failed


sys.exit(main())
