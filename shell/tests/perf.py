#!/usr/bin/env python3
"""Response and frame times while holding and tapping keys, idle redraws, and memory. Prints JSON.
Software rendering makes these numbers pessimistic; on a PC with a GPU, run the shell with TVOS_TRACE=1 instead.
key-to-frame starts when Qt handles the key. With software rendering a key pressed during an animation can wait 100 to 300 ms before that."""
import json, os, re, statistics, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from harness import Tv

tv = Tv(mock=["--art", os.environ.get("ART", "/tmp/art")])
def numbers(lines, what): return [float(re.search(r"([\d.]+) ms", l).group(1)) for l in lines if l.startswith("trace " + what)]
def summary(v): return dict(n=len(v), median=round(statistics.median(v), 1), p95=round(sorted(v)[int(len(v) * .95)], 1), max=max(v)) if v else {}
result = {}
for name, keys, pause in [("rows", "down down down down down down up up up up up up", .3), ("tiles", "down down " + "right " * 6 + "left " * 6, .25), ("repeat", "right " * 25 + "left " * 25, .0)]:
    n = len(tv.lines()); tv.keys(keys, pause); time.sleep(.5); new = tv.lines()[n:]
    result[name] = dict(key_to_frame=summary(numbers(new, "key-to-frame")), frame=summary([f for f in numbers(new, "frame") if f > 1]))
time.sleep(1); n = len(tv.lines()); time.sleep(2); result["idle_frames"] = len(numbers(tv.lines()[n:], "frame"))
status = open(f"/proc/{tv.shell.pid}/status").read()
result["memory_mb"] = {k: int(re.search(k + r":\s+(\d+)", status).group(1)) // 1024 for k in ("VmRSS", "RssAnon", "RssFile")}
print(json.dumps(result, indent=1)); tv.close()
