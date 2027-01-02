#!/usr/bin/env python3
"""Walks through the streaming apps with remote keys on a headless screen, against stand-ins for TVmaze, TMDB and appd.
Run in the builder after a build; needs the packages of apps/player/tests/tv.py. Pictures go to $OUT."""
import datetime, http.server, json, os, re, sys, tempfile, threading, time, urllib.parse
ROOT = os.path.abspath(os.path.dirname(os.path.abspath(__file__)) + "/../../..")
sys.path[:0] = [ROOT + "/apps/player/tests", ROOT + "/apps/youtube/tests/screens"]
import dbus, dbus.service, tv
from fake_youtube import picture

GENRES = ["Comedy", "Crime", "Science-Fiction", "Fantasy", "Drama"]
URLS = {1: "https://www.netflix.com/title/%d", 3: "https://www.amazon.com/dp/B%d", 310: "http://tv.apple.com/show/x/umc.cmc.%d", 287: "https://www.disneyplus.com/series/x/%d"}
KEY = "0123456789abcdef0123456789abcdef"
calls = []


def show(n, name, channel):
    return dict(id=n, name=name, type="Scripted", genres=[GENRES[n % 5], GENRES[n % 3]], premiered=f"{2010 + n % 15}-03-04", ended=None, rating={"average": 6 + n % 40 / 10}, weight=n % 101, averageRuntime=50, runtime=None,
                webChannel={"id": channel, "name": "x", "country": None}, officialSite=URLS[channel] % (80000000 + n), image={"medium": f"{api}/picture/{n}.png", "original": ""}, summary=f"<p><b>{name}</b> is about people &amp; what they do when nobody looks. " * 5 + "</p>")


class Fake(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def answer(self, o, status=200, kind="application/json"):
        b = o if isinstance(o, bytes) else json.dumps(o).encode()
        self.send_response(status); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(b))); self.end_headers()
        try: self.wfile.write(b)
        except OSError: pass
    def do_GET(self):
        u = urllib.parse.urlparse(self.path); q = dict(urllib.parse.parse_qsl(u.query, keep_blank_values=True)); p = u.path
        if p.startswith("/picture/") or p.startswith("/t/"): return self.answer(picture(int(re.sub(r"\D", "", p.split("/")[-1]) or 0), 100, 150), kind="image/png")
        calls.append((time.time(), self.path))
        if p == "/schedule/web":
            assert q["country"] == ""; d = int(q["date"][-2:])
            return self.answer([dict(id=d * 10 + i, airdate=q["date"], _embedded={"show": show(1000 + d * 10 + i, f"New on day {d}, {i}", [1, 3, 310, 287][i % 4])}) for i in range(8)])
        if p == "/singlesearch/shows":
            n = sum(map(ord, q["q"])) % 900 + 1
            return self.answer(None, 404) if q["q"] == "Dark" else self.answer(show(n, q["q"], 3 if q["q"] == "Ozark" else channel))
        if p == "/search/shows": return self.answer([dict(score=1, show=show(n, f"{q['q'].title()} {n}", [1, 3, 310][n % 3])) for n in range(1, 10)])
        if re.fullmatch(r"/shows/\d+", p):
            return self.answer(dict(show(5, "x", 1), _embedded=dict(seasons=[{"premiereDate": "2020-01-01"}, {"premiereDate": "2021-01-01"}, {"premiereDate": None}], images=[{"type": "background", "resolutions": {"original": {"url": f"{api}/picture/77.png"}}}],
                                                                   cast=[dict(person={"id": i, "name": f"Actor {i}", "image": {"medium": f"{api}/picture/{i}.png"}}, character={"name": f"Role {i}"}) for i in range(1, 9)])))
        if q.get("api_key") != KEY: return self.answer({"status_code": 7}, 401)
        if p == "/configuration": return self.answer({"images": {}})
        if p in ("/discover/movie", "/search/movie"): return self.answer({"results": [dict(id=n, title=f"Film {n}", poster_path=f"/{n}.png", backdrop_path=f"/{n}.png", release_date="2024-05-06", vote_average=7.34, overview="A film.", popularity=n) for n in range(1, 15)]})
        if p.endswith("/watch/providers"): return self.answer({"results": {"US": {"flatrate": [{"provider_id": 8 if "/3/" in p else 99}]}}})
        if p.startswith("/movie/"): return self.answer(dict(runtime=125, genres=[{"name": "Action"}], credits={"cast": [dict(id=1, name="Star", character="Hero", profile_path="/9.png")]}))
        self.answer({}, 404)


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fake); server.daemon_threads = True
api = f"http://127.0.0.1:{server.server_port}"; channel = 1
threading.Thread(target=server.serve_forever, daemon=True).start()
os.environ.update(TVOS_TVMAZE_API=api, TVOS_TMDB_API=api, TVOS_TMDB_IMAGES=api + "/t/p", TVOS_TRACE="1", LANG="en_US.UTF-8", LC_ALL="en_US.UTF-8")
closed = []; refuse = []


class Apps(tv.Apps):
    @dbus.service.method("org.tvos.Apps1", in_signature="ss")
    def Launch(self, i, o):
        if refuse: raise dbus.DBusException("no browser", name="org.tvos.Error." + refuse.pop())
        self.launched.append((str(i), json.loads(o)))
    @dbus.service.method("org.tvos.Apps1", in_signature="s", out_signature="s")
    def Get(self, i): return json.dumps({"id": str(i), "terms": {"name": "Terms", "url": "https://example.com/"}})
    @dbus.service.method("org.tvos.Apps1", in_signature="s")
    def Install(self, i): installed.append(str(i))
    @dbus.service.method("org.tvos.Apps1", in_signature="s")
    def Close(self, i): closed.append(str(i))
    @dbus.service.signal("org.tvos.Apps1", signature="sis")
    def InstallProgress(self, i, n, m): pass


installed = []; tv.Apps = Apps
t = tv.Tv(tempfile.mkdtemp())
def start(service, options={}): t.app = t.spawn([f"{tv.QT}/stream/tvos-stream", service, "--options", json.dumps(options)], service); t.name = service
focus = lambda: [l for l in t.log(t.name).splitlines() if "trace focus" in l][-1].split("|", 1)[1]
def expect(text, secs=6):
    try: t.wait(lambda: text in focus(), text, secs)
    except AssertionError: raise AssertionError(f"expected focus on {text!r}, it is on {focus()!r}; log: " + "\n".join(l for l in t.log(t.name).splitlines() if "trace" not in l)[-1500:]) from None
def launched(): t.wait(lambda: t.apps.launched, "a launch"); return t.apps.launched.pop(0)
def leave():
    for _ in range(7):
        if t.app.poll() is None: t.keys("back"); time.sleep(.4)
    t.wait(lambda: t.app.poll() is not None, "the app to close")

def rail():
    for _ in range(6):
        if "TitleCard" in focus(): t.keys("left"); time.sleep(.2)
    expect("Home")

# Netflix, from nothing
start("netflix"); expect("TitleCard", 10); t.shot("st-1-home", 1.5); first = focus()
assert len([c for c in calls if c[0] < calls[0][0] + 5]) <= 18, "too many requests at once"
t.keys("down"); t.shot("st-2-row"); t.keys("up"); expect(first)
t.keys("ok"); expect("Watch on Netflix"); t.shot("st-3-detail", 1.5)
t.keys("right ok"); expect("Saved"); t.keys("down"); expect("Actor 1"); t.shot("st-4-cast"); t.keys("up"); expect("Watch on")
t.keys("ok"); expect("Continue"); t.shot("st-5-first-time")
refuse.append("NotSupported"); t.keys("ok"); expect("Accept and install"); t.shot("st-6-chrome"); t.keys("ok"); t.wait(lambda: installed == ["chrome"], "Chrome's installation")
t.apps.InstallProgress("chrome", 40, ""); t.shot("st-7-installing"); t.apps.InstallProgress("chrome", 100, "")
app, o = launched(); assert app == "netflix-web" and re.fullmatch(r"https://www.netflix.com/watch/800\d{5}", o["url"]), (app, o)
t.shot("st-8-opening"); t.apps.ForegroundChanged("netflix-web"); time.sleep(.3)
t.keys("ok"); assert launched()[1] == o, "the second time there are no questions"; t.apps.ForegroundChanged("netflix-web")
t.keys("back"); expect("TitleCard"); t.keys("menu"); expect("Watch"); t.shot("st-9-menu"); t.keys("back")
rail(); t.keys("down ok"); expect("Open Netflix"); t.shot("st-10-films-no-key"); t.keys("down ok"); time.sleep(.5)
def entry(k):
    for c in k: t.keys(c, .02)
    time.sleep(.2); t.keys("Tab")
entry("f" * 32); expect("OK"); t.shot("st-11-wrong-key"); assert "does not know" not in focus(); t.keys("ok"); expect("Enter a TMDB key"); t.keys("ok"); time.sleep(.5)
entry(KEY); expect("OK"); t.keys("ok"); expect("Film 1"); t.shot("st-12-films", 1.5)
t.keys("ok"); expect("Find on Netflix"); t.shot("st-13-film", 1.2); t.keys("ok"); assert launched() == ("netflix-web", {"url": "https://www.netflix.com/search?q=Film%201"}); t.keys("back")
expect("Film 1"); t.keys("left"); expect("Films"); t.keys("down ok"); expect("own pages"); t.shot("st-14-more"); t.keys("ok"); assert launched()[1]["url"] == "https://www.netflix.com/browse"
t.keys("left up up up ok"); expect("Keyboard"); t.keys("right right ok left left ok down down down right ok"); time.sleep(2); t.shot("st-15-search"); t.keys("down down down down"); expect("Search"); t.keys("ok"); expect("Search on Netflix")
t.keys("ok"); assert launched()[1]["url"] == "https://www.netflix.com/search?q=cat"; t.keys("right"); expect("TitleCard"); assert "Film 3" in focus() or "Cat" in focus(), focus()
t.keys("left left"); expect("Keyboard"); leave(); assert closed == ["netflix-web"], closed

# The second start shows what the first one learnt, without asking for it again.
asked = {c[1] for c in calls if "search?" not in c[1].replace("singlesearch", "") and ("singlesearch" in c[1] or "schedule" in c[1])}; calls.clear(); t.apps.launched.clear()
start("netflix"); expect("TitleCard", 5); time.sleep(1); again = [c[1] for c in calls if c[1] in asked]; assert len(again) <= 1, again; t.shot("st-16-again"); leave()
# Prime Video: TVmaze only knows Amazon's shop for this title, so the app goes through the service's search. Opened by the TV's own search.
channel = 3; start("primevideo", {"url": "https://www.primevideo.com/search?phrase=blue%20sky"}); expect("Search on Prime Video", 10); t.shot("st-17-prime"); t.keys("right ok"); expect("Find on Prime Video"); t.keys("ok"); expect("Continue"); t.keys("ok")
app, o = launched(); assert app == "primevideo-web" and o["url"].startswith("https://www.primevideo.com/search?phrase=Blue%20Sky"), o; leave()
channel = 310; start("appletv"); expect("TitleCard", 25); t.shot("st-18-apple", 1); t.keys("ok"); expect("Watch on Apple TV"); t.keys("ok"); expect("Continue"); t.keys("ok"); assert launched()[1]["url"].startswith("https://tv.apple.com/show/x/umc.cmc."); leave()
# Disney+ has no address for a search: say what to do there.
channel = 287; start("disneyplus"); expect("TitleCard", 25); t.shot("st-19-disney", 1); t.keys("ok"); expect("Watch on Disney+"); t.keys("back"); expect("TitleCard"); rail(); t.keys("down ok"); expect("Film 1"); t.keys("ok"); expect("Find on Disney+"); t.keys("ok"); expect("Open Disney+"); t.shot("st-20-disney-film"); leave()
# No internet at all
server.shutdown(); server.server_close()
os.remove(t.dir + "/state/stream/shared-series.json"); start("netflix"); t.wait(lambda: "TitleCard" in focus() or "Open Netflix" in focus(), "something to do", 25); t.shot("st-21-offline"); leave()
logs = "".join(t.log(n) for n in ("netflix", "primevideo", "appletv", "disneyplus"))
# Leaving a page before it has loaded abandons the load, which Qt reports.
bad = [l for l in logs.splitlines() if "trace" not in l and "Cannot create delegate" not in l and any(w in l for w in ("Error", "not defined", "Unable to assign", "Unknown icon", "Binding loop", "non-existent", "Cannot", "failed: "))]
if bad: i = logs.index(bad[0]); raise AssertionError("\n".join(bad[:10]) + "\nafter:\n" + "\n".join(l for l in logs[:i].splitlines() if "focus" in l or "trace" not in l)[-700:] + "\nbefore:\n" + logs[i:i + 900])
print("screens: passed")
