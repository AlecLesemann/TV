"""Boots the OS in QEMU and drives it: keys, screenshots and a root shell on the serial port (debug kernel image only)."""
import json, os, re, shutil, socket, subprocess, tempfile, time

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.environ.get("TVOS_OUT", os.path.join(REPO, "out"))
OVMF = "/usr/share/OVMF/OVMF_CODE_4M.fd", "/usr/share/OVMF/OVMF_VARS_4M.fd"
GPU = os.environ.get("TVOS_VM_GPU", "virtio-gpu-pci")   # bochs-display survives sleep, virtio-gpu does not
KVM = os.access("/dev/kvm", os.W_OK)


class VM:
    def __init__(self, disk=None, cdrom=None, extra_disk=None, memory=3072, size=(1280, 720), keep_changes=False, nvram=None, sata=False):
        self.dir = tempfile.mkdtemp(prefix="tvos-vm-")
        self.log = open(os.path.join(self.dir, "serial.log"), "w")
        self.buffer = ""
        self.nvram = nvram or os.path.join(self.dir, "vars.fd")
        if not os.path.exists(self.nvram):
            shutil.copy(OVMF[1], self.nvram)
        qmp, ser = (os.path.join(self.dir, n) for n in ("qmp", "serial"))
        cmd = ["qemu-system-x86_64", "-machine", "q35", "-m", str(memory), "-smp", str(min(4, os.cpu_count())),
               "-display", "none", "-vga", "none", "-device", f"{GPU},xres={size[0]},yres={size[1]}",
               "-drive", f"if=pflash,format=raw,readonly=on,file={OVMF[0]}", "-drive", f"if=pflash,format=raw,file={self.nvram}",
               "-device", "qemu-xhci", "-device", "usb-kbd", "-nic", "user,model=virtio-net-pci",
               "-audiodev", "none,id=a", "-device", "intel-hda", "-device", "hda-duplex,audiodev=a",
               "-qmp", f"unix:{qmp},server,nowait", "-serial", f"unix:{ser},server,nowait"]
        cmd += ["-accel", "kvm", "-cpu", "host"] if KVM else ["-accel", "tcg,thread=multi", "-cpu", "Nehalem"]
        for i, d in enumerate(x for x in (disk, extra_disk) if x):
            snap = "off" if keep_changes else "on"
            cmd += ["-drive", f"if=none,id=d{i},file={d},format={'qcow2' if d.endswith('.qcow2') else 'raw'},snapshot={snap},cache=unsafe",
                    "-device", f"{'ide-hd' if sata else 'virtio-blk-pci'},drive=d{i},serial=disk{i},bootindex={i + 2}"]
        if cdrom:
            cmd += ["-drive", f"if=none,id=cd,file={cdrom},format=raw,readonly=on", "-device", "usb-storage,drive=cd,removable=on,bootindex=1"]
        self.started = time.time()
        self.proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=open(os.path.join(self.dir, "qemu.log"), "w"))
        self.qmp, self.serial = self._connect(qmp), self._connect(ser)
        self.serial.setblocking(False)
        self.qmp_file = self.qmp.makefile("rw")
        self.qmp_file.readline()
        self.command("qmp_capabilities")

    def _connect(self, path):
        for _ in range(100):
            try:
                s = socket.socket(socket.AF_UNIX)
                s.connect(path)
                return s
            except OSError:
                if self.proc.poll() is not None:
                    raise RuntimeError(open(os.path.join(self.dir, "qemu.log")).read())
                time.sleep(0.1)
        raise TimeoutError(path)

    def command(self, name, **args):
        self.qmp_file.write(json.dumps({"execute": name, "arguments": args}) + "\n")
        self.qmp_file.flush()
        while True:
            r = json.loads(self.qmp_file.readline())
            if "error" in r:
                raise RuntimeError(r["error"]["desc"])
            if "return" in r:
                return r["return"]

    def pump(self, seconds=0.2):
        end = time.time() + seconds
        while time.time() < end:
            try:
                d = self.serial.recv(65536).decode(errors="replace")
                self.buffer += d
                self.log.write(d); self.log.flush()
            except BlockingIOError:
                time.sleep(0.05)
            except ConnectionError:
                raise RuntimeError(f"the emulator stopped with exit code {self.proc.wait(10)}")

    def expect(self, pattern, timeout):
        end = time.time() + timeout
        while time.time() < end:
            m = re.search(pattern, self.buffer, re.S)
            if m:
                self.buffer = self.buffer[m.end():]
                return m
            if self.proc.poll() is not None:
                raise RuntimeError(f"the emulator stopped with exit code {self.proc.returncode}")
            self.pump()
        raise TimeoutError(f"no {pattern!r} on the serial port after {timeout}s; see {self.log.name}\n{self.buffer[-1500:]}")

    def wait_shell(self, timeout=600):
        end = time.time() + timeout
        while time.time() < end:
            self.serial.send(b"\necho re''ady\n")
            try:
                self.expect(r"ready", 5)
                self.pump(1); self.buffer = ""
                self.sh("stty -echo cols 500; PS1=; export TERM=dumb SYSTEMD_PAGER=cat SYSTEMD_COLORS=0; dmesg -n 1", 60)
                return
            except TimeoutError:
                pass
        raise TimeoutError("no root shell; is this the debug image?")

    def sh(self, cmd, timeout=120, check=True):
        """Run a command as root in the guest and return its output."""
        tag = f"{time.time_ns():x}"
        self.buffer = ""
        self.serial.setblocking(True)
        self.serial.sendall(f"echo B''{tag}; {{ {cmd}\n}} 2>&1; echo E''{tag}:$?\n".encode())
        self.serial.setblocking(False)
        m = self.expect(rf"B{tag}\r?\n(.*?)E{tag}:(\d+)", timeout)
        out = m[1].replace("\r", "").strip()
        if check and m[2] != "0":
            raise RuntimeError(f"guest command failed ({m[2]}): {cmd}\n{out}")
        return out

    def user(self, cmd, **k):
        """Run a command as the TV user, inside the session."""
        q = cmd.replace("'", "'\\''")
        return self.sh(f"runuser -u tv -- env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus "
                       f"sh -c 'export SWAYSOCK=$(ls -t /run/user/1000/sway-ipc.*.sock 2>/dev/null | head -1) WAYLAND_DISPLAY=wayland-1; {q}'", **k)

    def until(self, cmd, pattern, timeout=120, user=False, every=1):
        end, out = time.time() + timeout, ""
        while time.time() < end:
            out = (self.user if user else self.sh)(cmd, check=False)
            if re.search(pattern, out):
                return out
            time.sleep(every)
        raise TimeoutError(f"{cmd!r} never matched {pattern!r}; last output:\n{out}")

    def key(self, *names, hold=0.08):
        """QEMU key names: up, down, left, right, ret, esc, meta_l, ac_home, ..."""
        for n in names:
            self.command("send-key", keys=[{"type": "qcode", "data": n}], **{"hold-time": int(hold * 1000)})
            time.sleep(hold + 0.1)

    def screenshot(self, path):
        self.command("screendump", filename=os.path.abspath(path), format="png")

    def close(self):
        if self.proc.poll() is None:
            self.proc.kill()
            self.proc.wait()
