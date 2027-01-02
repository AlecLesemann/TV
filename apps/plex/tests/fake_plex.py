"""Stand-in for plex.tv and one Plex Media Server with films, two series and an album, after https://developer.plex.tv/pms/."""
import http.server, json, os, re, struct, subprocess, threading, urllib.parse, zlib

FILMS = ["Harbour Lights", "The Long Orbit", "Paper Mountains", "Nine Winters", "Salt Road", "A Quiet Engine", "Glass Harvest", "Kites Over Lisbon", "The Cartographer", "Low Tide", "Ember Street", "Northbound",
         "Field Notes", "Moth and Lantern", "The Second Moon", "Copper Sky", "Last Ferry Home", "Winterwren", "Tin Cathedral", "Blue Hour", "The Weaver", "Driftwood"]
GENRES = ["Drama", "Science Fiction", "Adventure", "Mystery"]


def picture(n, w, h):
    """A diagonal gradient in a colour of its own."""
    import colorsys
    r, g, b = (int(c * 255) for c in colorsys.hsv_to_rgb(n * 0.137 % 1, 0.65, 0.75))
    rows = b"".join(b"\0" + b"".join(bytes(int(c * (0.25 + 0.75 * (x / w + y / h) / 2)) for c in (r, g, b)) for x in range(w)) for y in range(h))
    part = lambda k, d: struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(rows, 1)) + part(b"IEND", b"")


class Fake(http.server.BaseHTTPRequestHandler):
    pin = False                 # the code has been typed in
    servers = True              # the account has one
    down = False
    seen, offsets, calls, folder = set(), {"101": 2400000, "3012": 600000}, [], ""
    def log_message(self, *a): pass
    def do_GET(self):
        u = urllib.parse.urlparse(self.path); q = dict(urllib.parse.parse_qsl(u.query)); Fake.calls.append((u.path, q))
        if u.path.startswith("/library/parts/"): return self.file(Fake.folder + "/film.mkv")
        r = self.answer(u.path, q)
        code, body = r if isinstance(r, tuple) else (200, r)
        kind = "image/png" if isinstance(body, bytes) else "application/json"
        body = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    do_POST = do_GET
    def file(self, path):
        size = os.path.getsize(path); m = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", "")); a = int(m[1]) if m else 0
        self.send_response(206 if m else 200); self.send_header("Accept-Ranges", "bytes"); self.send_header("Content-Length", str(size - a))
        if m: self.send_header("Content-Range", f"bytes {a}-{size - 1}/{size}")
        self.end_headers()
        try:
            with open(path, "rb") as f: f.seek(a); self.wfile.write(f.read())
        except OSError: pass

    # ---- the library ----
    def part(self, k): return {"Media": [{"height": 1080, "width": 1920, "videoCodec": "h264", "Part": [{"key": f"/library/parts/{k}/file.mkv", "Stream": [{"streamType": 1, "bitDepth": 8, "frameRate": 24}]}]}]}
    def played(self, k): return ({"viewCount": 1, "lastViewedAt": 1700000000} if k in Fake.seen else {}) | ({"viewOffset": Fake.offsets[k], "lastViewedAt": 1700000500} if k in Fake.offsets else {})
    def film(self, n):
        k = str(100 + n)
        return dict(self.part(k), ratingKey=k, type="movie", title=FILMS[n], year=1990 + n, duration=6000000 + n * 60000, contentRating="PG-13", librarySectionID=1, thumb=f"/thumb/{n}", art=f"/art/{n}", rating=7.4, audienceRating=8.2,
                    studio="Test Pictures", tagline="A tagline.", summary="A lighthouse keeper finds a letter that was never meant to arrive, and follows it across the sea to a town that no map shows. " * 2,
                    Genre=[{"tag": GENRES[n % 4]}], Director=[{"tag": "Dana Director"}], Role=[{"id": 900 + i, "tag": f"Actor {i + 1}", "role": f"Role {i + 1}", "thumb": f"/person/{i}"} for i in range(9)], **self.played(k))
    def show(self, s):
        left = [self.episode(s, a, e) for a in (1, 2) for e in range(1, 7)]
        seen = sum("viewCount" in e for e in left)
        return {"ratingKey": str(200 + s), "type": "show", "title": ["Station Eleven North", "Small Repairs"][s], "year": 2021, "contentRating": "TV-14", "librarySectionID": 2, "thumb": f"/thumb/{40 + s}", "art": f"/art/{40 + s}", "leafCount": 12, "viewedLeafCount": seen,
                "childCount": 2, "audienceRating": 8.9, "summary": "A radio crew at the edge of the ice listens for a signal that stopped eleven years ago.", "Genre": [{"tag": "Drama"}], "Role": self.film(0)["Role"][:6]}
    def season(self, s, a):
        seen = sum("viewCount" in self.episode(s, a, e) for e in range(1, 7))
        return {"ratingKey": f"{20 + s}0{a}", "type": "season", "title": f"Season {a}", "index": a, "parentRatingKey": str(200 + s), "parentTitle": self_title(s), "thumb": f"/thumb/{50 + a}", "leafCount": 6, "viewedLeafCount": seen}
    def episode(self, s, a, e):
        k = f"{3 + s}0{a}{e}"
        return dict(self.part(k), ratingKey=k, type="episode", title=f"Chapter {(a - 1) * 6 + e}", index=e, parentIndex=a, parentRatingKey=f"{20 + s}0{a}", grandparentRatingKey=str(200 + s), grandparentTitle=self_title(s), duration=2700000,
                    summary="The antenna ices over, and somebody has to climb.", thumb=f"/still/{s * 20 + a * 7 + e}", grandparentThumb=f"/thumb/{40 + s}", grandparentArt=f"/art/{40 + s}", **self.played(k))
    def album(self, n): return {"ratingKey": str(500 + n), "type": "album", "title": f"Album {n + 1}", "parentTitle": "The Sines", "year": 2000 + n, "thumb": f"/thumb/{60 + n}", "leafCount": 8}
    def meta(self, k):
        if k.startswith("1") and len(k) == 3: return self.film(int(k) - 100)
        if k in ("200", "201"): return self.show(int(k) - 200)
        if len(k) == 4 and k[0] == "2": return self.season(int(k[1]), int(k[3]))
        if len(k) == 4: return self.episode(int(k[0]) - 3, int(k[2]), int(k[3]))
        if k.startswith("5"): return self.album(int(k) - 500)

    def answer(self, p, q):
        base = f"http://127.0.0.1:{self.server.server_port}"
        if p == "/api/v2/pins": return {"id": 7, "code": "WXYZ", "authToken": None}
        if p == "/api/v2/pins/7": return {"id": 7, "code": "WXYZ", "authToken": "user" if Fake.pin else None}
        if p == "/api/v2/resources": return [{"name": "Attic PC", "provides": "server", "clientIdentifier": "attic", "accessToken": "tok", "connections": [{"uri": base, "local": True}]}] if Fake.servers else [{"name": "phone", "provides": "client"}]
        if Fake.down: return 503, {}
        if self.headers.get("X-Plex-Token") != "tok": return 401, {}
        def mc(**k): return {"MediaContainer": k}
        def page(v): a, n = int(q.get("X-Plex-Container-Start", 0)), int(q.get("X-Plex-Container-Size", 999)); return mc(totalSize=len(v), Metadata=v[a:a + n])
        def hub(i, t, v, **k): return {"hubIdentifier": i, "title": t, "Metadata": v, **k}
        films, shows = [self.film(n) for n in range(len(FILMS))], [self.show(0), self.show(1)]
        busy = [self.meta(k) for k in Fake.offsets]
        m = re.fullmatch(r"/library/metadata/(\d+)(/children)?", p)
        if m and not m[2]:
            x = self.meta(m[1])
            if x["type"] == "show" and q.get("includeOnDeck"): x["OnDeck"] = {"Metadata": next((e for a in (1, 2) for e in (self.episode(int(m[1]) - 200, a, n) for n in range(1, 7)) if "viewCount" not in e), None)}
            if q.get("includeMarkers"): x["Marker"] = [{"type": "intro", "startTimeOffset": 3000, "endTimeOffset": 60000}, {"type": "credits", "startTimeOffset": 100000, "endTimeOffset": 120000, "final": True}]
            return mc(Metadata=[x])
        if m:
            k = m[1]
            if len(k) == 3 and k[0] == "2": return page([self.season(int(k) - 200, a) for a in (1, 2)])
            if k[0] == "2": return page([self.episode(int(k[1]), int(k[3]), e) for e in range(1, 7)])
            return page([{"ratingKey": f"9{i}", "type": "track", "title": f"Track {i}", "parentTitle": "Album", "grandparentTitle": "The Sines", "duration": 200000, "index": i} for i in range(1, 9)])
        if p == "/library/sections": return mc(Directory=[{"key": "1", "type": "movie", "title": "Films"}, {"key": "2", "type": "show", "title": "Series"}, {"key": "3", "type": "artist", "title": "Music"}])
        if p == "/library/sections/1/all":
            v = [f for f in films if not (q.get("unwatched") and "viewCount" in f)]
            if "actor" in q: v = v[:3]
            return page(sorted(v, key=lambda f: -f["year"]) if q.get("sort", "").endswith(":desc") else sorted(v, key=lambda f: f["title"]))
        if p == "/library/sections/2/all": return page(shows)
        if p == "/library/sections/3/all": return page([self.album(n) for n in range(9)])
        if p.endswith("/collections"): return page([{"ratingKey": "700", "type": "collection", "title": "Sea stories", "childCount": 4, "thumb": "/thumb/70"}] if "/1/" in p else [])
        if p == "/library/collections/700/items": return page(films[:4])
        if p == "/hubs": return mc(Hub=[hub("home.continue", "Continue Watching", busy), hub("home.ondeck", "On Deck", busy), hub("home.movies.recent", "Recently Added Movies", films[:12], more=True, key="/library/sections/1/all?sort=addedAt:desc"),
                                        hub("home.television.recent", "Recently Added TV", [self.season(0, 2), self.show(1), self.episode(0, 1, 3)]), hub("home.music.recent", "Recently Added Music", [self.album(n) for n in range(6)])])
        if p.startswith("/hubs/sections/"): return mc(Hub=[hub("movie.inprogress.1", "Continue Watching", [b for b in busy if b["type"] == "movie"]), hub("movie.genre.1.176", "Top Movies in Drama", films[3:11]), hub("movie.topunwatched.1", "Top Unwatched Movies", films[10:])] if p.endswith("1") else [hub("tv.recent", "Recently Added", shows)])
        if p.endswith("/related"): return mc(Hub=[hub("movie.similar", "Related Movies", films[5:14])])
        if p == "/library/onDeck": return mc(Metadata=busy)
        if p == "/hubs/search":
            w = q["query"].lower(); hit = lambda v: [x for x in v if w in x["title"].lower()]
            return mc(Hub=[hub("movie", "Movies", hit(films), type="movie"), hub("show", "Shows", hit(shows), type="show"), hub("actor", "Actors", [], type="actor")])
        if p == "/photo/:/transcode": n = int(re.search(r"\d+", q["url"])[0]); w, h = (64, 36) if "art" in q["url"] or "still" in q["url"] else (60, 90); return picture(n, w, h)
        if p == "/:/scrobble": Fake.seen.update(self.leaves(q["key"])); [Fake.offsets.pop(k, 0) for k in self.leaves(q["key"])]; return mc()
        if p == "/:/unscrobble": Fake.seen.difference_update(self.leaves(q["key"])); return mc()
        if p == "/:/timeline":
            if int(q["time"]) > 20000: Fake.offsets[q["ratingKey"]] = int(q["time"])
            return mc()
        if p == "/identity": return mc()
        return 404, {}
    def leaves(self, k):
        if len(k) == 3 and k[0] == "2": return [f"{int(k[2]) + 3}0{a}{e}" for a in (1, 2) for e in range(1, 7)]
        return [f"{int(k[1]) + 3}0{k[3]}{e}" for e in range(1, 7)] if len(k) == 4 and k[0] == "2" else [k]


def self_title(s): return ["Station Eleven North", "Small Repairs"][s]
def start(folder):
    Fake.folder = folder
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=10:duration=120", "-f", "lavfi", "-i", "sine=frequency=440:duration=120", "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-g", "20", "-c:a", "aac", folder + "/film.mkv"], check=True)
    s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fake); s.daemon_threads = True
    threading.Thread(target=s.serve_forever, daemon=True).start()
    return f"http://127.0.0.1:{s.server_port}"
