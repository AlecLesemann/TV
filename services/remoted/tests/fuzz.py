"""Throws malformed, oversized, slow and random requests at tvos-remoted; read what it prints. Usage: fuzz.py BIN_DIR"""
import json, os, random, socket, subprocess, sys, tempfile, time
import dbus
B=subprocess.run(["dbus-daemon","--session","--fork","--print-address=1"],capture_output=True,text=True).stdout.strip()
os.environ["DBUS_SESSION_BUS_ADDRESS"]=B; os.environ["DBUS_SYSTEM_BUS_ADDRESS"]=B
os.environ["TVOS_STATE_DIR"]=tempfile.mkdtemp(); os.environ["TVOS_REMOTE_PORT"]="8791"
p=subprocess.Popen([sys.argv[1] + "/tvos-remoted"]); time.sleep(1)
r=dbus.Interface(dbus.SessionBus().get_object("org.tvos.Remote1","/org/tvos/Remote1"),"org.tvos.Remote1")
o=json.loads(r.StartPairing()); time.sleep(.3); ip=o["url"].split("/")[2].split(":")[0]
def go(b,wait=.5):
    s=socket.create_connection((ip,8791),2); s.settimeout(wait)
    try: s.sendall(b); return s.recv(4096)[:15]
    except OSError as e: return type(e).__name__
    finally: s.close()
h=f"Host: {ip}:8791\r\n"
j="Content-Type: application/json\r\n"
def post(path,body): b=body.encode(); return go((f"POST {path} HTTP/1.1\r\n{h}{j}Content-Length: {len(b)}\r\n\r\n").encode()+b)
print("ok page",go(f"GET / HTTP/1.1\r\n{h}\r\n".encode()))
print("rebinding",go(b"GET / HTTP/1.1\r\nHost: tv.evil.example:8791\r\n\r\n"))
print("traversal",go(f"GET /../../etc/passwd HTTP/1.1\r\n{h}\r\n".encode()))
print("big body",go(f"POST /pair HTTP/1.1\r\n{h}{j}Content-Length: 999999999999\r\n\r\n".encode()))
print("huge head",go(b"GET / HTTP/1.1\r\nX: "+b"a"*20000))
print("neg length",go(f"POST /pair HTTP/1.1\r\n{h}{j}Content-Length: -1\r\n\r\n".encode()))
for b in ['','null','[]','{"n":1}','{"n":"zz"}','{"n":"%s","mac":"","name":"x"}'%("0"*32),'{"n":"%s","mac":"%s","name":5}'%("0"*32,"0"*64),'['*9000]: print(" pair",b[:20],post("/pair",b))
for b in ['{"s":"","c":-1}','{"s":"x","c":1e99}','{"s":"x","c":1,"d":"é","m":"é"}']: print(" do",b,post("/do",b))
random.seed(1); t=time.time(); n=0
while time.time()-t<8:
    b=bytearray((f"POST /{random.choice(['pair','hello','do'])} HTTP/1.1\r\n{h}{j}Content-Length: 40\r\n\r\n"+'{"n":"%s","id":"a"}'%("0"*32)).encode())
    for _ in range(random.randint(0,6)): b[random.randrange(len(b))]=random.randrange(256)
    go(bytes(b),.05); n+=1
print("mutated",n,"alive",p.poll() is None)
c=[]
for _ in range(20):
    s=socket.create_connection((ip,8791),2); s.settimeout(.3); s.sendall(b"GET /"); c.append(s)
def shut(s):
    try: return s.recv(1)==b""
    except TimeoutError: return False
    except OSError: return True
print("one address, 20 slow connections: refused",sum(map(shut,c)))
t=time.time(); c[0].settimeout(15)
try: c[0].recv(1)
except OSError: pass
print("slow one dropped after %.0f s"%(time.time()-t)); [s.close() for s in c]; time.sleep(.3)
print("page again",go(f"GET / HTTP/1.1\r\n{h}\r\n".encode()),"still pairing",json.loads(r.Status())["pairing"],[l.split()[1] for l in open(f"/proc/{p.pid}/status") if "VmRSS" in l],"kB")
p.kill()
