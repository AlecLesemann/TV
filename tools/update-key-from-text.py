#!/usr/bin/env python3
"""The key that signs updates, as an OpenPGP key made from one secret text (TVOS_UPDATE_SECRET, 32 random bytes in base64).
update-key-from-text.py secret FILE | public FILE. The same text always gives the same key, so the text is the only thing to keep."""
import base64, hashlib, os, struct, sys
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat

MADE, NAME = 1798848000, b"SmartTV OS updates"   # part of the key: never change these
try: seed = base64.b64decode(os.environ["TVOS_UPDATE_SECRET"].strip(), validate=True)
except (KeyError, ValueError): seed = b""
if len(seed) != 32: sys.exit("TVOS_UPDATE_SECRET must be 32 bytes in base64")
key = Ed25519PrivateKey.from_private_bytes(seed)
mpi = lambda b: (lambda n: struct.pack(">H", n.bit_length()) + n.to_bytes((n.bit_length() + 7) // 8, "big"))(int.from_bytes(b, "big"))
packet = lambda tag, body: bytes([0xC0 | tag, 255]) + struct.pack(">I", len(body)) + body
sub = lambda kind, body: bytes([len(body) + 1, kind]) + body
public = (b"\x04" + struct.pack(">I", MADE) + b"\x16" + bytes.fromhex("092b06010401da470f01")
          + mpi(b"\x40" + key.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)))
framed = b"\x99" + struct.pack(">H", len(public)) + public
print_ = hashlib.sha1(framed).digest()
hashed = sub(2, struct.pack(">I", MADE)) + sub(27, b"\x03") + sub(33, b"\x04" + print_)   # made, certify and sign, fingerprint
head = b"\x04\x13\x16\x08" + struct.pack(">H", len(hashed)) + hashed
digest = hashlib.sha256(framed + b"\xb4" + struct.pack(">I", len(NAME)) + NAME + head + b"\x04\xff" + struct.pack(">I", len(head))).digest()
sig = key.sign(digest); unhashed = sub(16, print_[-8:])
signature = head + struct.pack(">H", len(unhashed)) + unhashed + digest[:2] + mpi(sig[:32]) + mpi(sig[32:])
private = mpi(seed)
secret = public + b"\x00" + private + struct.pack(">H", sum(private) & 0xFFFF)
what, path = sys.argv[1:]
with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600 if what == "secret" else 0o644), "wb") as f:
    f.write(packet(5, secret) if what == "secret" else packet(6, public)); f.write(packet(13, NAME) + packet(2, signature))
