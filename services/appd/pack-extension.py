#!/usr/bin/env python3
"""Pack the webnav extension as CRX3 and write the browser policy that installs it.

usage: pack-extension.py SOURCE KEY.pem DESTDIR
KEY.pem is created when missing. It only fixes the extension's id; keep it out of the repository.
"""
import hashlib, io, json, pathlib, struct, subprocess, sys, zipfile

src, key, dest = (pathlib.Path(p) for p in sys.argv[1:4])
SHARE = "usr/share/tvos/webnav"


def openssl(*args, data=None):
    return subprocess.run(["openssl", *args], input=data, stdout=subprocess.PIPE, check=True).stdout


def field(number, data):
    def varint(n):
        out = b""
        while n > 127:
            out += bytes([n & 127 | 128])
            n >>= 7
        return out + bytes([n])
    return varint(number << 3 | 2) + varint(len(data)) + data


if not key.exists():
    key.parent.mkdir(parents=True, exist_ok=True)
    openssl("genpkey", "-quiet", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(key))
public = openssl("pkey", "-in", str(key), "-pubout", "-outform", "DER")
crx_id = hashlib.sha256(public).digest()[:16]
ext_id = "".join(chr(ord("a") + int(c, 16)) for c in crx_id.hex())

buf = io.BytesIO()
with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
    for f in sorted(src.iterdir()):
        if f.is_file():
            z.writestr(zipfile.ZipInfo(f.name, (2026, 1, 1, 0, 0, 0)), f.read_bytes(), zipfile.ZIP_DEFLATED)
archive = buf.getvalue()
signed = field(1, crx_id)
sig = openssl("dgst", "-sha256", "-sign", str(key),
              data=b"CRX3 SignedData\0" + struct.pack("<I", len(signed)) + signed + archive)
header = field(2, field(1, public) + field(2, sig)) + field(10000, signed)

out = dest / SHARE
out.mkdir(parents=True, exist_ok=True)
(out / "webnav.crx").write_bytes(b"Cr24" + struct.pack("<II", 3, len(header)) + header + archive)
version = json.loads((src / "manifest.json").read_text())["version"]
(out / "updates.xml").write_text(
    "<?xml version='1.0' encoding='UTF-8'?>\n"
    "<gupdate xmlns='http://www.google.com/update2/response' protocol='2.0'>\n"
    f"  <app appid='{ext_id}'><updatecheck codebase='file:///{SHARE}/webnav.crx' version='{version}'/></app>\n</gupdate>\n")

policy = json.loads((src.parent / "data/chrome-policy.json").read_text())
policy["ExtensionSettings"] = {
    ext_id: {"installation_mode": "force_installed", "update_url": f"file:///{SHARE}/updates.xml"},
    "*": {"installation_mode": "blocked"},
}
managed = dest / "etc/opt/chrome/policies/managed"
managed.mkdir(parents=True, exist_ok=True)
(managed / "tvos.json").write_text(json.dumps(policy, indent=2) + "\n")
print(ext_id)
