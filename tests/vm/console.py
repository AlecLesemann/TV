#!/usr/bin/env python3
"""Keep one VM running and drive it from other terminals.
  console.py start [--disk F] [--cdrom F] [--extra F] [--keep]   (run in the background)
  console.py sh CMD | user CMD | key NAME... | shot FILE | qmp COMMAND [JSON] | stop"""
import argparse, json, os, socket, sys, traceback
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vm import VM, OUT
SOCK = os.environ.get("TVOS_CONSOLE", "/tmp/tvos-console")   # a different path for each VM


def serve(a):
    vm = VM(disk=a.disk, cdrom=a.cdrom, extra_disk=a.extra, keep_changes=a.keep)
    if os.path.exists(SOCK):
        os.unlink(SOCK)
    s = socket.socket(socket.AF_UNIX); s.bind(SOCK); s.listen()
    ready = False
    while True:
        c, _ = s.accept()
        kind, *rest = c.makefile("r").readline().rstrip("\n").split("\x1f")
        try:
            if kind in ("sh", "user") and not ready:
                vm.wait_shell(); ready = True
            out = {"sh": lambda: vm.sh(rest[0], check=False), "user": lambda: vm.user(rest[0], check=False),
                   "key": lambda: vm.key(*rest), "shot": lambda: vm.screenshot(rest[0]), "qmp": lambda: json.dumps(vm.command(rest[0], **json.loads(rest[1] if rest[1:] else "{}"))), "stop": lambda: vm.close()}[kind]()
        except Exception:
            out = traceback.format_exc()
        try:
            c.sendall(((out or "") + "\n").encode()); c.close()
        except OSError:
            pass   # the client gave up waiting
        if kind == "stop":
            return


if sys.argv[1] == "start":
    p = argparse.ArgumentParser()
    p.add_argument("--disk", default=os.path.join(OUT, "tvos.img")); p.add_argument("--cdrom"); p.add_argument("--extra"); p.add_argument("--keep", action="store_true")
    serve(p.parse_args(sys.argv[2:]))
else:
    s = socket.socket(socket.AF_UNIX); s.connect(SOCK)
    s.sendall(("\x1f".join(sys.argv[1:]) + "\n").encode())
    while d := s.recv(65536):
        sys.stdout.buffer.write(d)
