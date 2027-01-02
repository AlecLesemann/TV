"""A small stand-in for Spotify's accounts service, Web API and download server."""
import base64, hashlib, http.server, io, json, os, re, sys, tarfile, threading, urllib.parse
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE + "/../../youtube/tests/screens")
from fake_youtube import picture


class Fake(http.server.BaseHTTPRequestHandler):
    calls, challenge, saved, refresh, tokens, dir = [], None, set(), "R1", 0, ""
    def log_message(self, *a): pass
    def answer(self, o, status=200, kind="application/json"):
        b = o if isinstance(o, bytes) else b"" if o is None else json.dumps(o).encode()
        self.send_response(status); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(b))); self.end_headers()
        try: self.wfile.write(b)
        except OSError: pass
    def o(self, kind, n, **k):
        pics = [{"url": f"http://127.0.0.1:{self.server.server_port}/picture/{n * 7 + len(kind)}.png", "width": w, "height": w} for w in (640, 300, 64)]
        r = dict(type=kind, id=str(n), uri=f"spotify:{kind}:{n}", name=f"{kind.title()} {n}", images=pics, **k)
        if kind == "track": del r["images"]; r.update(name=f"Song {n}", duration_ms=200000 + n * 1000, explicit=n % 5 == 0, artists=[self.o("artist", 1, name_=0)], album=self.o("album", n % 9))
        if kind == "artist": r["name"] = f"Artist {n}"; r.pop("name_", 0)
        if kind == "album": r.update(artists=[{"id": "1", "uri": "spotify:artist:1", "type": "artist", "name": "Artist 1"}], release_date="2024-05-01", total_tracks=12)
        if kind == "playlist": r.update(owner={"display_name": "Test Listener"}, items={"total": 120})
        if kind == "show": r.update(publisher="A Publisher")
        return r
    def many(self, kind, a, b, wrap=lambda x: x, total=None): return dict(items=[wrap(self.o(kind, i)) for i in range(a, b)], total=total or b, next="x" if total and b < total else None)
    def handle_any(self, method):
        u = urllib.parse.urlparse(self.path); q = dict(urllib.parse.parse_qsl(u.query)); raw = self.rfile.read(int(self.headers["Content-Length"] or 0)).decode()
        Fake.calls.append((method, u.path, q, raw)); p = u.path
        if p.startswith("/picture/"): n = int(re.search(r"\d+", p)[0]); return self.answer(picture(n, 120, 120), kind="image/png")
        if p == "/soloist.tar.gz":
            b = io.BytesIO(); t = tarfile.open(fileobj=b, mode="w:gz"); t.add(HERE + "/fake_soloist.py", "release/soloist"); t.close(); return self.answer(b.getvalue(), kind="application/gzip")
        if p == "/api/token":
            f = dict(urllib.parse.parse_qsl(raw))
            if f["grant_type"] == "authorization_code":
                right = base64.urlsafe_b64encode(hashlib.sha256(f["code_verifier"].encode()).digest()).decode().rstrip("=")
                if f["code"] != "C" or right != Fake.challenge: return self.answer({"error": "invalid_grant"}, 400)
            elif f["refresh_token"] != Fake.refresh: return self.answer({"error": "invalid_grant", "error_description": "Refresh token revoked"}, 400)
            Fake.tokens += 1; Fake.refresh = f"R{Fake.tokens + 1}"
            return self.answer(dict(access_token=f"A{Fake.tokens}", refresh_token=Fake.refresh, expires_in=3600))
        if self.headers["Authorization"] != f"Bearer A{Fake.tokens}": return self.answer({"error": {"status": 401, "message": "expired"}}, 401)
        p = p.removeprefix("/v1/"); off = int(q.get("offset", 0) or 0)
        if p == "me": return self.answer(dict(id="tester", display_name="Test Listener", images=[]))
        if p == "me/player/recently-played": return self.answer(dict(items=[{"track": self.o("track", i)} for i in range(14)]))
        if p == "me/top/tracks": return self.answer(self.many("track", 20, 40))
        if p == "me/top/artists": return self.answer(self.many("artist", 1, 20))
        if p == "me/following": return self.answer(dict(artists=self.many("artist", 1, 12)))
        if p == "me/playlists": return self.answer(self.many("playlist", 1, 30))
        if p == "me/albums": return self.answer(self.many("album", 1, 20, lambda a: {"album": a}))
        if p == "me/shows": return self.answer(self.many("show", 1, 5, lambda a: {"show": a}))
        if p == "me/tracks": return self.answer(self.many("track", off, off + 50, lambda t: {"track": t}, 130))
        if p == "playlists/2/items": return self.answer({"error": {"status": 403, "message": "Forbidden"}}, 403)
        if re.match(r"playlists/\d+/items", p): return self.answer(self.many("track", off, min(120, off + 50), lambda t: {"item": t}, 120))
        if re.match(r"albums/\d+/tracks", p): return self.answer(dict(items=[{k: v for k, v in self.o("track", i).items() if k != "album"} for i in range(12)], total=12))
        if re.match(r"artists/\d+/albums", p): return self.answer(self.many("album", 1, 8))
        if m := re.fullmatch(r"(album|artist|playlist|show|track)s/(\d+)", p): return self.answer(self.o(m[1], int(m[2])))
        if p == "search": return self.answer({k + "s": self.many(k, 1, 11) if k != "playlist" else dict(items=[None, self.o(k, 3)]) for k in q["type"].split(",")})
        if p == "me/library/contains": return self.answer([q["uris"] in Fake.saved])
        if p == "me/library": (Fake.saved.add if method == "PUT" else Fake.saved.discard)(q["uris"]); return self.answer(None)
        if p == "me/player/devices": return self.answer(dict(devices=[dict(id="D", name="SmartTV", is_restricted=False)] if os.path.exists(Fake.dir + "/active") else []))
        if p == "me/player/play":
            b = json.loads(raw); uris = b.get("uris") or [f"spotify:track:{i}" for i in range(120)]; at = b.get("offset", {}).get("uri")
            json.dump(dict(context=b.get("context_uri", ""), uris=uris, index=uris.index(at) if at else 0), open(Fake.dir + "/r", "w")); os.rename(Fake.dir + "/r", Fake.dir + "/remote"); return self.answer(None, 204)
        self.answer({"error": {"status": 404, "message": "Not found"}}, 404)
    def do_GET(self): self.handle_any("GET")
    def do_POST(self): self.handle_any("POST")
    def do_PUT(self): self.handle_any("PUT")
    def do_DELETE(self): self.handle_any("DELETE")


def start(folder):
    Fake.dir = folder
    s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fake); threading.Thread(target=s.serve_forever, daemon=True).start()
    return f"http://127.0.0.1:{s.server_port}"
