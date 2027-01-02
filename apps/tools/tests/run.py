"""The Tools app on a headless screen: every tool is opened and used with remote keys, against a stand-in for the web.
Run in the builder: run.py TOOLS_APP BIN_DIR OUT_DIR [1 | 2]"""
import http.server, json, os, sys, threading, time, urllib.parse
APP, BIN, OUT = sys.argv[1:4]; HALF = (sys.argv[4:] or [""])[0]
sys.argv = ["run.py", APP, BIN + "/tvos-settingsd", OUT, "none"]
exec(compile(open(os.path.dirname(os.path.abspath(__file__)) + "/../../settings/tests/run.py").read().split("\ntry:\n")[0], "run.py", "exec"))

ASKED = []
class Web(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        u = urllib.parse.unquote(self.path); ASKED.append(u); body = None
        if "frankfurter" in u: body = json.dumps(dict(base="EUR", date="2027-01-01", rates=dict(USD=1.1, CAD=1.5, GBP=.85, JPY=170, MXN=20)))
        elif "stations/search" in u and "de1" in u: self.send_error(503); return
        elif "stations/search" in u: body = json.dumps([dict(name=n, url_resolved=f"http://127.0.0.1:{web.server_port}/stream/{i}", stationuuid=str(i), country="Canada", tags="jazz,blues", bitrate=128) for i, n in enumerate(["Jazz FM", "Radio Two", "Jazz FM", "Night Waves"])])
        elif "page/definition/remote" in u: body = json.dumps({"en": [{"partOfSpeech": "Noun", "definitions": [{"definition": "A device used to <a>operate</a> something from a distance."}, {"definition": "Short for remote control."}]}, {"partOfSpeech": "Adjective", "definitions": [{"definition": "Far away."}]}]})
        elif "rss" in u: body = "<rss>" + "".join(f"<item><title>Headline {i} from {u.split('/')[3]}</title><description>&lt;p&gt;What happened, in a few sentences.&lt;/p&gt;</description><link>https://news.example/{i}</link><pubDate>{time.strftime('%a, %d %b %Y %H:%M:%S GMT', time.gmtime(time.time() - 3000 * i))}</pubDate></item>" for i in range(1, 8)) + "</rss>"
        if body is None: self.send_error(404); return
        self.send_response(200); self.end_headers(); self.wfile.write(body.encode())
    def log_message(self, *a): pass
web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Web); threading.Thread(target=web.serve_forever, daemon=True).start()
def tool(name):
    global app
    if app: app.kill(); app.wait()
    app = run(APP, f"--web=http://127.0.0.1:{web.server_port}", *(["--options", json.dumps({"tool": name})] if name else []), log="app"); time.sleep(1.5)
def type_(s): text(s); keys("Tab")

try:
    os.makedirs(T + "/bin"); open(T + "/bin/ffplay", "w").write(f"#!/bin/sh\necho \"$@\" >> {T}/ffplay\nexec sleep 99\n"); os.chmod(T + "/bin/ffplay", 0o755)
    open(T + "/bin/pw-play", "w").write(f"#!/bin/sh\necho ring >> {T}/rings\nsleep .2\n"); os.chmod(T + "/bin/pw-play", 0o755); os.environ["PATH"] = T + "/bin:" + os.environ["PATH"]
    mock(SES, "Shell1", [("Toast", "ss", "", ""), ("ShowOverlay", "s", "", "")])
    open(T + "/sway.conf", "w").write(f"output * mode {MODE} scale {SCALE}\noutput * bg #000000 solid_color\ndefault_border none\nxwayland disable\n")
    run("sway", "-c", T + "/sway.conf", log="sway"); os.environ["WAYLAND_DISPLAY"] = wait(lambda: [f for f in os.listdir(T) if f.startswith("wayland-") and "lock" not in f][0])
    run("wtype", "-s", "3600000", log="wtype"); run(DAEMON, log="settingsd"); wait(lambda: SES.name_has_owner("org.tvos.System1")); S = api("Settings1")
    run(BIN + "/tvos-remoted", log="remoted"); wait(lambda: SES.name_has_owner("org.tvos.Remote1"))
    get = lambda k: json.loads(S.Get(k)); rings = lambda k: [r for r in get("tools.rings") if r["kind"] == k]
    if HALF in ("", "1"):
        tool("alarms"); keys("ok"); shot("time"); keys("up right down*2 ok"); time.sleep(.4); keys("down*2 ok"); check("alarm", bool(wait(lambda: rings("alarm")))); a = rings("alarm")[0]
        os.environ["TZ"] = get("system.timezone"); time.tzset(); check("its time and days", (time.localtime(a["at"] / 1000)[3:5], a["days"]), ((8, 58), [1, 2, 3, 4, 5])); shot("alarms")
        keys("down ok"); time.sleep(.3); keys("ok"); check("alarm off", bool(wait(lambda: rings("alarm")[0]["on"] is False)))
        tool("timers"); keys("down*3 ok"); check("timer", bool(wait(lambda: rings("timer")))); t = rings("timer")[0]; check("five minutes", 295 < t["at"] / 1000 - time.time() <= 300); time.sleep(.5); shot("timers"); keys("up*9 ok"); time.sleep(.3); keys("ok"); check("one more minute", bool(wait(lambda: rings("timer")[0]["length"] == 360000)))
        tool("reminders"); keys("ok"); time.sleep(.3); type_("Bins out"); time.sleep(.4); keys("down ok"); time.sleep(.3); keys("ok"); time.sleep(.3); keys("down*2 ok"); check("weekly reminder", bool(wait(lambda: rings("reminder")))); r = rings("reminder")[0]; check("tomorrow, weekly", (time.localtime(r["at"] / 1000).tm_yday != time.localtime().tm_yday, len(r["days"]))  , (True, 1)); shot("reminders")
        tool("stopwatch"); keys("ok"); time.sleep(.7); keys("right ok ok"); shot("stopwatch")
        tool("lists"); keys("ok"); time.sleep(.3); type_("Milk"); check("on the list", bool(wait(lambda: get("tools.lists")[0][1] == [["Milk", False]]))); keys("down ok"); check("ticked", bool(wait(lambda: get("tools.lists")[0][1] == [["Milk", True]]))); shot("lists")
        tool("calendar"); shot("calendar"); keys("right*2 left down"); shot("calendar-moved")
        tool("calculator"); text("200+10%"); shot("calculator"); text("="); keys("ok"); shot("calculator-done")
        tool("tip"); shot("tip"); tool("units"); shot("units")
        tool("currency"); time.sleep(.5); shot("currency"); keys("down*3 ok"); check("turned around", bool(wait(lambda: get("tools.currency") == [100, "USD", "CAD"])))
        tool("clocks"); shot("clocks"); tool("sky"); shot("sky-empty"); S.Set("weather.place", '["Vancouver", 49.28, -123.12]'); time.sleep(.5); shot("sky"); tool(""); shot("tools")
    if HALF in ("", "2"):
        tool("radio"); time.sleep(.5); shot("radio"); keys("down*3 ok"); check("station plays", bool(wait(lambda: "/stream/0" in open(T + "/ffplay").read()))); check("second server", any("fi1" in a and "search" in a for a in ASKED)); check("counted", bool(wait(lambda: any("json/url/0" in a for a in ASKED))))
        shot("radio-playing"); keys("up*4 ok"); check("kept", bool(wait(lambda: get("tools.stations") and get("tools.stations")[0][0] == "Jazz FM"))); keys("back"); shot("tools-playing")
        tool("sounds"); keys("down ok"); check("waves", bool(wait(lambda: "brown" in open(T + "/ffplay").read()))); shot("sounds"); keys("ok"); time.sleep(.5); check("and off", subprocess.run(["pgrep", "-c", "-P", str(app.pid)], capture_output=True, text=True).stdout.strip(), "0")
        tool("breathing"); keys("ok"); time.sleep(3); shot("breathing")
        tool("workout"); shot("workout"); keys("ok"); time.sleep(5.6); shot("workout-going"); check("rang", os.path.exists(T + "/rings")); keys("ok"); shot("workout-paused"); time.sleep(1.5); shot("workout-paused-2"); keys("back"); shot("workout-back")
        tool("news"); time.sleep(.8); shot("news"); keys("down*3 ok"); time.sleep(.5); shot("story"); keys("back")
        tool("dictionary"); keys("ok"); time.sleep(.3); type_("Remote"); time.sleep(.8); shot("dictionary")
        tool("dice"); keys("ok"); time.sleep(.2); shot("dice-rolling", 0); time.sleep(1.2); shot("dice"); keys("right ok"); time.sleep(1.4); shot("coin")
        tool("wheel"); keys("ok"); time.sleep(.5); shot("wheel-turning", 0); time.sleep(5); shot("wheel")
        tool("scores"); keys("up*3 right up"); check("scores", bool(wait(lambda: get("tools.scores") == [["Home", 3], ["Away", 1]]))); shot("scores")
        tool("wifi"); keys("ok"); time.sleep(.3); type_("Guests"); time.sleep(.4); type_("welcome;123"); check("Wi-Fi", bool(wait(lambda: get("tools.guest_wifi") == ["Guests", "welcome;123"]))); time.sleep(.5); shot("wifi")
        check("the code can be scanned", subprocess.run(["zbarimg", "-q", "--raw", OUT + "/wifi.png"], capture_output=True, text=True).stdout.strip(), "WIFI:T:WPA;S:Guests;P:welcome\\;123;;")
        tool("screen"); shot("screen-white"); keys("right*5"); shot("screen-steps"); keys("right"); shot("screen-grid"); keys("right"); shot("screen-bars"); keys("right"); shot("screen-text")
    check("no warnings", warnings(), [])
    print("     ", [l for l in open(f"/proc/{app.pid}/status") if l.startswith("VmRSS")])
finally:
    for p in procs[::-1]:
        try: os.kill(p, 15) if isinstance(p, int) else p.kill()
        except OSError: pass
print("FAILED: " + ", ".join(fails) if fails else "ALL PASSED"); sys.exit(bool(fails))
