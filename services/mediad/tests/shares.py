#!/usr/bin/env python3
"""Real SMB and NFS shares through tvos-mountd and tvos-mediad. Changes the system it runs on (users, servers, mounts), so
run it with shares-vm.sh, which gives it a throwaway virtual machine."""
import dbus, json, os, subprocess, sys, time, unittest

BIN = os.environ.get("TVOS_BIN", "/work/target/release")
CONF = os.path.dirname(os.path.abspath(__file__)) + "/../../../image/overlay/usr/share/dbus-1/system.d/org.tvos.Mount1.conf"
CAPS = "+sys_admin,+dac_read_search,+dac_override,+setuid,+setgid,+net_bind_service,+chown,+fowner"  # as in tvos-mountd.service
sh = lambda c, **k: subprocess.run(c, shell=True, check=True, **k)


def wait(f, what, secs=60):
    end = time.time() + secs
    while time.time() < end:
        try:
            r = f()
            if r: return r
        except dbus.DBusException: pass
        time.sleep(0.3)
    raise AssertionError("timed out: " + what)


def call(method, *a):
    r = dbus.Interface(session.get_object("org.tvos.Media1", "/org/tvos/Media1", introspect=False), "org.tvos.Media1").get_dbus_method(method)(*a, signature={"Browse": "suu"}.get(method, "s" * len(a)), timeout=60)
    return json.loads(r) if r and r[:1] in ("{", "[") else r and str(r)
def add(**k): return call("AddSource", json.dumps(k))
def error(**k):
    try: add(**k)
    except dbus.DBusException as e: return e.get_dbus_name().rsplit(".", 1)[-1]
def titles(parent): return [i["title"] for i in call("Browse", parent, 0, 100)["items"]]
def source(i): return next(s for s in call("Sources") if s["id"] == i)
def mediad():
    return subprocess.Popen(["setpriv", "--reuid=1000", "--regid=1000", "--clear-groups", BIN + "/tvos-mediad"], env={**os.environ, "HOME": "/home/tv", "TVOS_STATE_DIR": "/home/tv/state", "TVOS_MEDIA_DIR": "/home/tv/media"})


class Shares(unittest.TestCase):
    def check(self, i):
        wait(lambda: titles("src:" + i), "the files on " + i)
        wait(lambda: "Quiet Hill" in titles("cat:movies"), "the film from " + i)
        film = next(x for x in call("Browse", "cat:movies", 0, 100)["items"] if x["title"] == "Quiet Hill")
        url = call("Playback", film["id"], "")["url"]
        path = url.removeprefix("file://").replace("%20", " ").replace("%28", "(").replace("%29", ")")
        # The TV user can read it, and nobody can write it.
        sh(f"setpriv --reuid=1000 --regid=1000 --clear-groups cmp '{path}' '/srv/media/Quiet Hill (2015).mp4'")
        self.assertNotEqual(subprocess.run(["touch", os.path.dirname(path) + "/x"], stderr=subprocess.DEVNULL).returncode, 0)
        options = next(l.split()[3] for l in open("/proc/self/mounts") if i in l).split(",")
        self.assertTrue({"ro", "nosuid", "nodev", "noexec"} <= set(options), options)

    def gone(self, i):
        call("RemoveSource", i)
        self.assertNotIn(i, open("/proc/self/mounts").read())
        self.assertNotIn("Quiet Hill", titles("cat:movies"))

    def test_1_smb_password(self):
        good = dict(kind="smb", address="127.0.0.1", share="Films", user="ann", password="p,w =1#")
        self.assertEqual(error(**{**good, "password": "wrong"}), "Denied")
        self.assertEqual(error(**{**good, "share": "Nothing"}), "NotFound")
        self.assertEqual(len(call("Sources")), 1)             # failures leave nothing behind
        i = add(**good); self.check(i)
        self.assertEqual([f for f in os.listdir("/run/tvos/net") if f.startswith(".")], [])   # no password file stays
        self.gone(i)

    def test_2_smb_guest(self):
        i = add(kind="smb", address="127.0.0.1", share="Open"); self.check(i); self.gone(i)

    def test_3_list_shares(self):
        names = [s["name"] if isinstance(s, dict) else s for s in call("Shares", "127.0.0.1", "ann", "p,w =1#")]
        self.assertEqual(sorted(names), ["Films", "Open"])

    def test_4_nfs(self):
        self.assertEqual(error(kind="nfs", address="127.0.0.1", share="/srv/nothing"), "Denied")
        i = add(kind="nfs", address="127.0.0.1", share="/srv/media"); self.check(i); self.gone(i)

    def test_5_server_goes_and_returns(self):
        global media
        i = add(kind="smb", address="127.0.0.1", share="Films", user="ann", password="p,w =1#"); self.check(i)
        media.terminate(); media.wait(); media = mediad()     # as after switching the TV off and on
        wait(lambda: source(i)["available"], "the share after a restart")
        sh("pkill smbd"); time.sleep(1)
        t = time.time(); call("Browse", "", 0, 40); self.assertLess(time.time() - t, 1, "a lost server holds up the library")
        wait(lambda: not source(i)["available"], "the share to be reported missing", 150); print("missed after %.0f s" % (time.time() - t))
        t = time.time(); call("Browse", "", 0, 40); self.assertLess(time.time() - t, 1)
        sh("smbd -D")
        wait(lambda: source(i)["available"], "the share to come back", 200)
        self.check(i); self.gone(i)


if __name__ == "__main__":
    sh("""useradd -u 1000 -m tv 2>/dev/null || true; useradd -M ann; mkdir -p /srv/media /home/tv/media /run/dbus /run/samba /usr/share/dbus-1/system.d
mount -t tmpfs media /srv/media
ffmpeg -v error -f lavfi -i testsrc=size=320x180:rate=10:duration=30 -c:v libx264 -preset ultrafast '/srv/media/Quiet Hill (2015).mp4'
chown -R tv:tv /home/tv; chmod -R a+rX /srv
mkdir -p /etc/samba; cat > /etc/samba/smb.conf <<X
[global]
map to guest = Bad User
interfaces = lo
[Films]
path = /srv/media
valid users = ann
[Open]
path = /srv/media
guest ok = yes
X
printf 'p,w =1#\\np,w =1#\\n' | smbpasswd -s -a ann; smbd -D
echo '/srv/media 127.0.0.1(ro,fsid=1,no_subtree_check,insecure)' > /etc/exports
mount -t nfsd nfsd /proc/fs/nfsd; mkdir -p /var/lib/nfs/v4recovery; rpcbind || true; exportfs -a; rpc.nfsd 2; rpc.mountd""")
    sh(f"cp {CONF} /usr/share/dbus-1/system.d/; dbus-daemon --system --fork")
    sh(f"setpriv --reuid=1000 --regid=1000 --clear-groups dbus-daemon --session --fork --address=unix:path=/home/tv/bus")
    os.environ["DBUS_SESSION_BUS_ADDRESS"] = "unix:path=/home/tv/bus"
    helper = subprocess.Popen(["setpriv", "--no-new-privs", "--bounding-set=-all," + CAPS, BIN + "/tvos-mountd"])
    media = mediad()
    # The session bus only accepts its own user.
    os.setresuid(1000, 1000, 0); session = dbus.SessionBus(); os.setresuid(0, 0, 0)
    wait(lambda: session.name_has_owner("org.tvos.Media1") and dbus.SystemBus().name_has_owner("org.tvos.Mount1"), "services")
    r = unittest.main(exit=False, warnings="ignore", verbosity=2).result
    print("RESULT", "pass" if r.wasSuccessful() else "fail")
