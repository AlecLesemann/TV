#!/usr/bin/env python3
"""End-to-end tests of the built images in QEMU.

  run.py system           boot, remote, app launch, Home, crash recovery, memory (needs out/tvos.img)
  run.py respond|crashes  only that part of 'system'
  run.py install          install from out/test.iso ('tools/tv iso --debug') to an empty disk and start from it
  run.py release          the same with the ISO that people download; look at the screenshots afterwards
  run.py update DIR       update from a signed release in DIR ('tools/tv release --debug', built with a higher TVOS_VERSION),
                          and start the new version
  run.py fallback         start with a newer version that cannot boot and check that the working one comes back
Without KVM everything runs many times slower than on a PC, so times are only comparable between runs.
"""
import functools, http.server, json, os, re, shutil, subprocess, sys, tempfile, threading, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vm import VM, OUT, REPO, KVM

results = []
SHOTS = os.path.join(OUT, "shots")


def check(name, ok, detail=""):
    results.append((name, bool(ok)))
    print(("PASS " if ok else "FAIL ") + name + (f": {detail}" if detail != "" else ""), flush=True)


def step(name, f):
    try:
        r = f()
        check(name, True, r if isinstance(r, (str, int, float)) and not isinstance(r, bool) else "")
        return r
    except Exception as e:
        check(name, False, str(e)[-600:])


def wait_ui(vm, timeout=300):
    vm.wait_shell()
    vm.until("ls /run/user/1000/", "tvos-shell-started", timeout, every=3)
    return f"{time.time() - vm.started:.0f}s after power on"


def fg(vm, want, timeout=60):
    vm.until("tvosctl foreground", rf"^{want}$", timeout, user=True)


def respond(vm):
    """Time from a key press reaching the shell to the next frame, with software rendering under emulation: a trend, not what a PC shows."""
    vm.user("systemctl --user set-environment TVOS_TRACE=1; systemctl --user restart tvos-shell")
    time.sleep(25)
    since = vm.sh("date '+%F %T'")
    for key in ["down"] * 4 + ["right"] * 6 + ["left"] * 6 + ["up"] * 4:
        vm.sh(f"/usr/libexec/tvos/tvos-fakeremote {key}"); time.sleep(.5)
    log = vm.sh(f"journalctl --no-pager -o cat --since '{since}' | grep key-to-frame || true")
    ms = sorted(float(x) for x in re.findall(r"key-to-frame ([\d.]+) ms", log))
    check("key presses are measured", len(ms) >= 10, f"{len(ms)} presses, median {ms[len(ms) // 2]:.0f} ms, slowest {ms[-1]:.0f} ms" if ms else log[-300:])
    vm.user("systemctl --user unset-environment TVOS_TRACE; systemctl --user restart tvos-shell")
    time.sleep(20)


def crashes(vm):
    vm.user("tvosctl launch settings"); fg(vm, "settings")
    vm.sh("pkill -SEGV -x tvos-settings")
    step("an app crash returns to the home screen", lambda: fg(vm, "") or "")
    old = vm.sh("pidof tvos-shell"); vm.sh("pkill -SEGV -x tvos-shell")
    step("the shell restarts after a crash", lambda: vm.until(f"pidof tvos-shell | grep -v {old}", r"\d", 30) and "")
    vm.sh("pkill -KILL -x sway")
    step("the display restarts after a crash", lambda: vm.until("systemctl --user is-active tvos-shell; swaymsg -t get_tree | grep -c tvos-shell", r"active\n[1-9]", 90, user=True) and "")
    for d in ("settingsd", "appd", "mediad"):
        vm.sh(f"pkill -KILL -x tvos-{d}")
        step(f"{d} restarts after a crash", lambda: vm.until(f"systemctl --user is-active tvos-{d}", "^active", 20, user=True) and "")


def part(f):
    """One part of the system suite on a fresh machine."""
    vm = VM(disk=os.path.join(OUT, "tvos.img"))
    try:
        step("interface is on screen", lambda: wait_ui(vm))
        vm.user("tvosctl set system.setup_complete true; systemctl --user restart tvos-shell")
        time.sleep(25)
        f(vm)
    finally:
        vm.close()


def system():
    vm = VM(disk=os.path.join(OUT, "tvos.img"))
    try:
        step("interface is on screen", lambda: wait_ui(vm))
        step("system settles without failed units", lambda: vm.until("systemctl is-system-running; systemctl --failed --no-legend", r"^running", 180, every=4) and "")
        check("no failed user units", vm.user("systemctl --user --failed --no-legend") == "")
        check("no login prompt or other console on the TV", vm.sh("systemctl list-units 'getty@*' --no-legend") == "")
        step("wired network connects", lambda: vm.until("nmcli -t -f STATE g", "^connected", 60) and "")
        vm.user("tvosctl set system.setup_complete true")
        vm.user("systemctl --user restart tvos-shell")
        time.sleep(25)
        vm.screenshot(f"{SHOTS}/home.png")
        remote = "/usr/libexec/tvos/tvos-fakeremote"
        step("app opens", lambda: (vm.user("tvosctl launch settings"), fg(vm, "settings")) and "")
        time.sleep(12)
        vm.screenshot(f"{SHOTS}/settings.png")
        step("Home on a USB remote returns to the home screen", lambda: (vm.sh(f"{remote} home"), fg(vm, "")) and "")
        step("volume keys work", lambda: (vm.sh(f"{remote} volup"), vm.until("tvosctl get audio.volume", "^5[1-9]$", 20, user=True))[1])
        respond(vm)
        crashes(vm)
        time.sleep(20)
        vm.screenshot(f"{SHOTS}/after-crashes.png")
        used = int(vm.sh("free -m | awk '/Mem/{print $3}'"))
        check("memory in use at the home screen is under 900 MB", used < 900, f"{used} MB")
        print(vm.sh("ps -eo rss,comm --sort=-rss | head -8; systemd-analyze time; systemd-analyze blame --no-pager | grep service | head -12"))
        # User data survives, the system itself cannot be changed.
        check("system files are read-only", "Read-only" in vm.sh("touch /usr/x 2>&1; true"))
    finally:
        vm.close()


def install():
    target = os.path.join(tempfile.mkdtemp(prefix="tvos-inst-"), "disk.img")
    subprocess.run(["truncate", "-s", "24G", target], check=True)
    vm = VM(disk=target, cdrom=os.path.join(OUT, "test.iso"), keep_changes=True, sata=True)
    try:
        vm.wait_shell()
        step("installer starts from the ISO", lambda: vm.until("systemctl --user is-active tvos-installer; pidof tvos-installer", r"active\n\d", 240, user=True, every=3) and "")
        time.sleep(35)
        vm.screenshot(f"{SHOTS}/install-1.png")
        vm.key("ret"); time.sleep(10); vm.key("ret"); time.sleep(8)          # welcome, first disk
        vm.screenshot(f"{SHOTS}/install-2.png")
        check("nothing is written before confirming", vm.sh("lsblk -no NAME $(readlink -f /dev/disk/by-id/ata-*disk0) | wc -l") == "1")
        vm.key("down", "ret")
        step("installation finishes", lambda: vm.until("lsblk -no PARTLABEL /dev/disk/by-id/ata-*disk0; efibootmgr", "(?s)tvos-esp.*tvos_.*tvos-data.*SmartTV OS", 240, every=4) and "")
        time.sleep(8)
        vm.screenshot(f"{SHOTS}/install-3.png")
        vm.sh("sync")
    finally:
        vm.close()
    vm = VM(disk=target, keep_changes=True, sata=True)
    try:
        step("the installed disk starts by itself", lambda: wait_ui(vm))
        check("root and data come from the disk", vm.sh("findmnt -no SOURCE / /var; findmnt -no SOURCE /var").split() != [] and "/dev/sd" in vm.sh("findmnt -no SOURCE /"))
    finally:
        vm.close()
        shutil.rmtree(os.path.dirname(target))


def release():
    """The ISO people get: no root shell, so the disk file and screenshots (out/shots/release-*.png, to be looked at) tell the result."""
    iso = next(os.path.join(OUT, f) for f in os.listdir(OUT) if f.startswith("SmartTV-OS-") and f.endswith(".iso"))
    target = os.path.join(tempfile.mkdtemp(prefix="tvos-rel-"), "disk.img")
    subprocess.run(["truncate", "-s", "24G", target], check=True)
    parts = lambda: open(target, "rb").read(64 * 512).decode("utf-16-le", errors="replace")     # the names in the partition table
    vm = VM(disk=target, cdrom=iso, keep_changes=True, sata=True)
    try:
        time.sleep(260 if not KVM else 40)
        vm.screenshot(f"{SHOTS}/release-1.png")
        vm.key("ret"); time.sleep(10); vm.key("ret"); time.sleep(8)
        vm.screenshot(f"{SHOTS}/release-2.png")
        check("nothing is written before confirming", "tvos" not in parts())
        vm.key("down", "ret")
        end = time.time() + 300
        while time.time() < end and "tvos-data" not in parts():
            time.sleep(3)
        check("the disk is partitioned", "tvos-data" in parts())
        time.sleep(150 if not KVM else 30)
        vm.screenshot(f"{SHOTS}/release-3.png")
        vm.serial.send(b"\necho sh''ell\n"); vm.pump(5)
        check("no shell on the serial port", "shell" not in vm.buffer)
    finally:
        vm.close()
    vm = VM(disk=target, keep_changes=True, sata=True)
    try:
        time.sleep(260 if not KVM else 40)
        vm.screenshot(f"{SHOTS}/release-4.png")
        vm.key("ret"); time.sleep(10)
        vm.screenshot(f"{SHOTS}/release-5.png")
    finally:
        vm.close(); shutil.rmtree(os.path.dirname(target))


def update(release):
    new = next(f[5:-4] for f in os.listdir(release) if f.endswith(".efi"))
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=release)
    handler.func.log_message = lambda *a: None
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    disk = os.path.join(tempfile.mkdtemp(prefix="tvos-upd-"), "disk.img")
    subprocess.run(["cp", "--sparse=always", os.path.join(OUT, "tvos.img"), disk], check=True)
    vm = VM(disk=disk, keep_changes=True)
    call = "busctl --system call org.tvos.Update1 /org/tvos/Update1 org.tvos.Update1 "
    try:
        step("old version starts", lambda: wait_ui(vm))
        vm.until("nmcli -t -f STATE g", "^connected", 60)
        vm.sh("echo keep > /var/lib/tvos/marker; mkdir -p /run/sysupdate.d; for f in /usr/lib/sysupdate.d/*; do "
              f"sed 's#^Path=http.*#Path=http://10.0.2.2:{server.server_port}/#' $f > /run/sysupdate.d/${{f##*/}}; done")
        vm.sh(call + "Check")
        step("the new version is found", lambda: vm.until(call + "Status", new.replace(".", r"\."), 60) and new)
        # Nobody asks for it: automatic updates are on by default.
        step("the update is downloaded, verified and written by itself", lambda: vm.until(call + "Status", r'state\W+ready', 400, every=5) and "")
        # The new partition name takes a moment to reach udev, where lsblk reads it.
        step("both versions are on the disk", lambda: vm.until("lsblk -no PARTLABEL /dev/vda | grep -c tvos_", "^2$", 20) and "")
        print(vm.sh("ls /efi/EFI/Linux"))
        vm.sh("systemctl reboot", check=False)
        time.sleep(10); vm.buffer = ""; vm.started = time.time()
        step("the new version starts", lambda: wait_ui(vm))
        check("it is the new version", vm.sh("grep IMAGE_VERSION /usr/lib/os-release").endswith(new))
        check("user data is still there", vm.sh("cat /var/lib/tvos/marker") == "keep")
        step("it is marked as good", lambda: vm.until("ls /efi/EFI/Linux", rf"tvos_{new}\.efi", 200, every=4) and "")
    finally:
        vm.close(); server.shutdown()
        shutil.rmtree(os.path.dirname(disk))


def fallback():
    """A version that cannot start is given up after its tries, without anyone touching the TV."""
    d = tempfile.mkdtemp(prefix="tvos-fb-")
    disk, bad, esp = os.path.join(d, "disk.img"), os.path.join(d, "bad.efi"), None
    subprocess.run(["cp", "--sparse=always", os.path.join(OUT, "tvos.img"), disk], check=True)
    good = next(f for f in os.listdir(OUT) if f.endswith(".debug.efi"))
    version = good[5:-10]
    data = open(os.path.join(OUT, good), "rb").read()
    fake = "9" * len(version)                     # same length, so the file stays valid
    open(bad, "wb").write(data.replace(f"PARTLABEL=tvos_{version}".encode(), f"PARTLABEL=tvos_{fake}".encode()))
    subprocess.run(["mcopy", "-i", f"{disk}@@1M", bad, f"::EFI/Linux/tvos_{fake}+2-0.efi"], check=True)
    vm = VM(disk=disk, keep_changes=True)
    try:
        step("the working version comes back by itself", lambda: wait_ui(vm, 600))
        files = vm.sh("ls /efi/EFI/Linux")
        check("the failed version was tried and given up", f"tvos_{fake}+0-2.efi" in files, files)
    finally:
        vm.close(); shutil.rmtree(d)


if __name__ == "__main__":
    os.makedirs(SHOTS, exist_ok=True)
    what = sys.argv[1] if len(sys.argv) > 1 else "system"
    t = time.time()
    try:
        {"system": system, "install": install, "release": release, "update": update, "fallback": fallback,
         "respond": lambda: part(respond), "crashes": lambda: part(crashes)}[what](*sys.argv[2:])
    except Exception as e:
        check("test run", False, repr(e)[-800:])
    bad = [n for n, ok in results if not ok]
    print(f"{what}: {len(results) - len(bad)} passed, {len(bad)} failed in {time.time() - t:.0f}s")
    sys.exit(bool(bad))
