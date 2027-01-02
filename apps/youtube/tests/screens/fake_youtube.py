"""A small stand-in for YouTube's Data API and Google's device sign-in, for looking at the screens."""
import colorsys, http.server, json, re, struct, threading, urllib.parse, zlib

WORDS = ["Building a cabin", "Lo-fi mix for a rainy evening", "How engines work", "The deepest lake on Earth, explained in far too much detail", "Pasta in ten minutes", "Retro console repair", "Night train across the Alps", "Chess: the perfect trap"]
CHANNELS = [f"Channel {n}" for n in ("Atlas", "Birch", "Cobalt", "Dune", "Ember", "Fjord")]


def channel(i): return f"UC{i:022d}"


def picture(n, w=160, h=90):
    """A gradient in a colour that depends on n, as a PNG."""
    r, g, b = (int(c * 255) for c in colorsys.hls_to_rgb(n * 47 % 360 / 360, .45, .5))
    rows = b"".join(b"\0" + bytes(v * (x + y + 60) // (w + h + 60) for x in range(w) for v in (r, g, b)) for y in range(h))
    part = lambda k, d: struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(rows)) + part(b"IEND", b"")


class Fake(http.server.BaseHTTPRequestHandler):
    calls, approved, liked = [], False, {}
    def log_message(self, *a): pass
    def answer(self, o, status=200, kind="application/json"):
        b = o if isinstance(o, bytes) else json.dumps(o).encode()
        self.send_response(status); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(b))); self.end_headers()
        try: self.wfile.write(b)
        except OSError: pass  # a picture that scrolled away
    def snippet(self, title, c, n, seed):
        return dict(title=title, channelTitle=CHANNELS[c], channelId=channel(c), publishedAt=f"2026-12-{28 - n % 27:02d}T10:00:00Z", liveBroadcastContent="live" if n % 17 == 5 else "none",
                    thumbnails={"medium": {"url": f"http://127.0.0.1:{self.server.server_port}/picture/{seed}.png"}})
    def video(self, i):
        n = int(re.sub(r"\D", "", i) or 0)
        return dict(id=i, snippet=self.snippet(f"{WORDS[n % 8]} {n}", n % 6, n, n), contentDetails={"duration": f"PT{n % 3}H{n % 50 + 2}M{n % 60}S" if n % 3 else f"PT{n % 50 + 2}M9S"}, statistics={"viewCount": str(n * 73519), "commentCount": str(n * 31)}, status={"embeddable": True})
    def do_POST(self):
        body = dict(urllib.parse.parse_qsl(self.rfile.read(int(self.headers["Content-Length"] or 0)).decode()))
        self.calls.append((self.path, body))
        if self.path.startswith("/videos/rate?"):
            q = dict(urllib.parse.parse_qsl(self.path.split("?")[1]))
            if self.headers["Content-Length"] is None: return self.answer({}, 411)
            Fake.liked = {**Fake.liked, q["id"]: q["rating"]}; self.send_response(204); self.end_headers(); return
        if self.path == "/device/code": return self.answer(dict(device_code="D", user_code="WXYZ-ABCD", verification_url="https://www.google.com/device", expires_in=1800, interval=1))
        if self.path == "/token" and body["grant_type"] != "refresh_token" and not Fake.approved: return self.answer({"error": "authorization_pending"}, 428)
        if self.path == "/token": return self.answer(dict(access_token="A", refresh_token="R", expires_in=3600))
        self.answer({})
    def do_GET(self):
        u = urllib.parse.urlparse(self.path); q = dict(urllib.parse.parse_qsl(u.query)); self.calls.append((u.path, q))
        if u.path.startswith("/picture/"):
            n = int(re.search(r"\d+", u.path)[0])
            return self.answer(picture(n), kind="image/png")
        if u.path in ("/commentThreads", "/comments"):
            if q.get("key", "")[:4] != "AIza": return self.answer({"error": {"errors": [{"reason": "insufficientPermissions"}], "message": "scopes"}}, 403)
            one = lambda i, text: {"id": f"c{i}", "snippet": {"authorDisplayName": f"@viewer{i}", "authorProfileImageUrl": "", "textDisplay": text, "likeCount": i * 700, "publishedAt": "2026-12-20T10:00:00Z"}}
            if u.path == "/comments": return self.answer({"items": [one(i, f"Reply {i} to {q['parentId']}") for i in range(3)]})
            return self.answer({"items": [{"snippet": {"topLevelComment": one(i, f"Comment {i} <b>as written</b>"), "totalReplyCount": i % 4}} for i in range(30)], "nextPageToken": "2"})
        if self.headers["Authorization"] != "Bearer A": return self.answer({"error": {"errors": [{"reason": "authError"}], "message": "no"}}, 401)
        p = u.path.strip("/")
        if p == "videos/getRating": return self.answer({"items": [{"videoId": q["id"], "rating": Fake.liked.get(q["id"], "none")}]})
        if p == "videos": ids = q["id"].split(",") if "id" in q else [f"v{i}" for i in (range(100, 130) if "chart" in q else range(200, 212))]; return self.answer({"items": [self.video(i) for i in ids]})
        if p == "channels": return self.answer({"items": [{"id": channel(0), "snippet": {"title": "Test Viewer", "thumbnails": {}}}]})
        if p == "subscriptions": return self.answer({"items": [{"snippet": dict(self.snippet(CHANNELS[i], i, i, i), resourceId={"channelId": channel(i)})} for i in range(6)]})
        if p == "playlists": return self.answer({"items": [{"id": f"PL{i}", "snippet": self.snippet(f"Playlist {i}", 0, i, 50 + i), "contentDetails": {"itemCount": i + 1}} for i in range(4)]})
        if p == "playlistItems":
            base = int(re.sub(r"\D", "", q["playlistId"]) or 0) * 100 + 1000 + (48 if "pageToken" in q else 0)
            return self.answer({"items": [{"contentDetails": {"videoId": f"v{base + i}", "videoPublishedAt": f"2026-12-{28 - i % 27:02d}T10:00:00Z"}} for i in range(int(q["maxResults"]))], **({} if "pageToken" in q else {"nextPageToken": "2"})})
        if p == "search": return self.answer({"items": [{"id": {"channelId": channel(1)}, "snippet": self.snippet("Birch &amp; co", 1, 1, 1)}] + [{"id": {"videoId": f"v{i}"}, "snippet": self.snippet("x", 1, i, i)} for i in range(300, 320)]})
        self.answer({"error": {"message": "unknown"}}, 404)


def start():
    s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fake); threading.Thread(target=s.serve_forever, daemon=True).start()
    return f"http://127.0.0.1:{s.server_port}"
