#!/usr/bin/env python3
"""A stand-in for Soloist: the command line, files and WebSocket events that its documentation describes."""
import base64, hashlib, json, os, socket, struct, sys, threading, time
if "--version" in sys.argv: print("soloist 1.0-fake"); sys.exit()
data = os.environ["XDG_DATA_HOME"] + "/soloist"
if sys.argv[1:] == ["setup-api-key"]:
    k = sys.stdin.readline().strip(); open(data + "/key", "w").write(k); sys.exit()
assert os.path.exists(data + "/key"), "no key"
name = sys.argv[sys.argv.index("--device-name") + 1]
FAKE = os.environ["FAKE_DIR"]              # the test reads and writes files there
if os.path.exists(FAKE + "/expired"): os.remove(FAKE + "/expired"); sys.exit(10)
if not open(data + "/key").read().startswith("key-"): print("waiting for login\nlogin failed: make sure the API key is valid", flush=True)
clients, S = [], dict(status="idle", index=0, queue=[], at=0, when=0, shuffle=False, repeat="off", context="")
base = os.environ["TVOS_SPOTIFY_API"].rsplit("/", 1)[0]


def entity(uri):
    kind, n = uri.split(":")[1:3]
    ent = lambda u, t, nm, **d: dict(uri=u, entity_type=t, decorations=dict(identity={"name": nm}, **d))
    cover = {"cover": [{"url": f"{base}/picture/{n}.png", "size": "large"}]}
    if kind != "track": return ent(uri, kind, f"{kind.title()} {n}", visual_identity=cover)
    return ent(uri, "track", f"Song {n}", visual_identity=cover, creators=[ent("spotify:artist:1", "artist", "The Sines")], parent={"entity": ent("spotify:album:3", "album", "Album 3")}, playback={"duration_ms": 200000, "content_ratings": []})


def frame(o):
    b = json.dumps(o).encode(); return b"\x81" + (bytes([len(b)]) if len(b) < 126 else b"\x7e" + struct.pack(">H", len(b))) + b
def tell(o, only=None):
    for c in ([only] if only else clients):
        try: c.sendall(frame(o))
        except OSError: pass
def logged(): return os.path.exists(FAKE + "/paired")
def auth(only=None): tell(dict(type="auth_state", logged_in=logged(), is_active=False, device_name=name), only)
def position():
    return dict(position_ms=int(S["at"] + (time.time() - S["when"]) * 1000 if S["status"] == "playing" else S["at"]), timestamp_ms=int(time.time() * 1000), speed=1.0 if S["status"] == "playing" else 0.0)
def options(): return dict(shuffle=S["shuffle"], repeat=S["repeat"], playback_speed=1.0, modes={})
def state(only=None):
    q = S["queue"]
    tell(dict(type="playback_state", status=S["status"], item=entity(q[S["index"]]) if q else None, context=entity(S["context"]) if S["context"] else None, position=position(), volume=100, options=options(), audio_quality={"tier": "very_high", "source_bit_depth": None}), only)
    tell(dict(type="queue_changed", previous=[], upcoming=[dict(uid=u, source="context", item=entity(u)) for u in q[S["index"] + 1:][:10]]), only)
def start(context, uris, index):
    S.update(status="playing", context=context, queue=uris, index=index, at=0, when=time.time()); state()
def command(c, m):
    open(FAKE + "/commands", "a").write(json.dumps(m) + "\n")
    k = m["command"]
    if k == "get_auth_state": return auth(c)
    if not logged(): return tell(dict(type="error", message="command requires authentication"), c)
    if k in ("get_state", "get_queue"): return state(c)
    if k == "play" and "uri" in m: start(*((m["uri"], [f"spotify:track:{i}" for i in range(12)], 0) if ":track:" not in m["uri"] else ("", [m["uri"]], 0)))
    elif k in ("play", "pause"): S.update(at=position()["position_ms"], when=time.time(), status="playing" if k == "play" else "paused"); tell(dict(type="playback_changed", status=S["status"])); tell(dict(type="position_sync", **position()))
    elif k in ("skip_next", "skip_prev"): S.update(index=max(0, min(len(S["queue"]) - 1, S["index"] + (1 if k == "skip_next" else -1))), at=0, when=time.time()); state()
    elif k == "seek": S.update(at=m["position_ms"], when=time.time()); tell(dict(type="position_sync", **position()))
    elif k == "set_shuffle": S["shuffle"] = m["enabled"]; tell(dict(type="options_changed", options=options()))
    elif k.startswith("set_repeat"): S["repeat"] = ("context" if k.endswith("context") else "track") if m["enabled"] else "off"; tell(dict(type="options_changed", options=options()))
    elif k == "activate": open(FAKE + "/active", "w").close()
    tell(dict(type="command_result", command=k), c)
def exactly(c, n):
    b = b""
    while len(b) < n:
        d = c.recv(n - len(b))
        if not d: raise OSError
        b += d
    return b
def serve(c):
    head = b""
    while b"\r\n\r\n" not in head: head += c.recv(4096)
    key = next(l.split(b":", 1)[1].strip() for l in head.split(b"\r\n") if l.lower().startswith(b"sec-websocket-key"))
    c.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + base64.b64encode(hashlib.sha1(key + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest()) + b"\r\n\r\n")
    clients.append(c); auth(c)
    try:
        while True:
            a, n = exactly(c, 2); n &= 127
            if n == 126: n = struct.unpack(">H", exactly(c, 2))[0]
            mask = exactly(c, 4); b = bytes(v ^ mask[i % 4] for i, v in enumerate(exactly(c, n)))
            if a & 15 == 8: break
            if a & 15 == 1: command(c, json.loads(b))
    except OSError: pass
    clients.remove(c); c.close()


s = socket.create_server(("127.0.0.1", 0))
open(data + "/ws.port", "w").write(str(s.getsockname()[1]))
def watch():
    was = logged()
    while True:
        time.sleep(.1)
        if logged() != was: was = not was; auth()
        try: o = json.load(open(FAKE + "/remote")); os.remove(FAKE + "/remote"); start(o["context"], o["uris"], o["index"])
        except (OSError, ValueError): pass
threading.Thread(target=watch, daemon=True).start()
while True: threading.Thread(target=serve, args=(s.accept()[0],), daemon=True).start()
