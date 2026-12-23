#!/usr/bin/env python3
"""Generate an empty-password gnome-keyring v1 (binary) login.keyring.

Format per gnome-keyring 42.1 pkcs11/secret-store/gkm-secret-binary.c:
  header "GnomeKeyring\n\r\0\n" | major,minor,crypto,hash = 0,0,0,0
  | utf8 label | u64 mtime | u64 ctime | u32 flags | u32 lock_timeout
  | u32 hash_iterations | salt[8] | 4x u32 reserved | u32 num_items(=0)
  | u32 crypto_size | AES128-CBC( MD5(rest-of-plaintext) + items )
KDF (egg_symkey_generate_simple, SHA256): d0 = SHA256(password||salt);
d_i = SHA256(d_{i-1}) for iterations-1 more; key=digest[0:16], iv=digest[16:32].
Empty password => d0 = SHA256(salt).
"""
import hashlib, struct, subprocess, sys, os

label = b"login"
iterations = 2048
salt = bytes.fromhex("0123456789abcdef")

d = hashlib.sha256(salt).digest()
for _ in range(iterations - 1):
    d = hashlib.sha256(d).digest()
key, iv = d[:16], d[16:32]

# Empty collection: encrypted plaintext = 16-byte MD5 of the (empty) item data
plain = hashlib.md5(b"").digest()
assert len(plain) == 16

cipher = subprocess.run(
    ["openssl", "enc", "-aes-128-cbc", "-nopad",
     "-K", key.hex(), "-iv", iv.hex()],
    input=plain, check=True, capture_output=True).stdout
assert len(cipher) == 16

out = bytearray()
out += b"GnomeKeyring\n\r\0\n"
out += bytes([0, 0, 0, 0])
out += struct.pack(">I", len(label)) + label
out += struct.pack(">Q", 0)          # mtime
out += struct.pack(">Q", 0)          # ctime
out += struct.pack(">I", 0)          # flags
out += struct.pack(">I", 0)          # lock_timeout
out += struct.pack(">I", iterations)
out += salt
out += b"\x00" * 16                  # 4 reserved uint32
out += struct.pack(">I", 0)          # num_items
out += struct.pack(">I", len(cipher))
out += cipher

path = sys.argv[1] if len(sys.argv) > 1 else "login.keyring"
with open(path, "wb") as f:
    f.write(bytes(out))
print(f"wrote {path}: {len(out)} bytes")
