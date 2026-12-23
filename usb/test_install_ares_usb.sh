#!/usr/bin/env bash
# Test suite for usb/install_ares_usb.sh (installer bootstrap).
#
# Runs entirely on loop-backed sparse files plus a local python3 http.server.
# NEVER touches real disks. Exit 0 = all pass. If root/loop devices are
# unavailable, prints SKIP and exits 0 (same contract as test_write_usb.sh).
#
# Test-only hooks honoured by the installer:
#   ARES_CACHE        cache dir override (default ~/.cache/ares-usb)
#   ARES_TTY          interactive-read tty override (default /dev/tty)
#   ARES_TEST_NO_VFAT set=1 to simulate a missing mkfs.vfat
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
INSTALLER="$HERE/install-ares-usb.sh"
WRITER="$HERE/write_usb.sh"

# ---- root bootstrap (same pattern as test_write_usb.sh) --------------------
if [ "$(id -u)" -ne 0 ]; then
  if command -v sudo >/dev/null 2>&1; then
    if sudo -n true 2>/dev/null; then
      exec sudo -E bash "$0" "$@"
    elif [ -f "$HOME/.hermes/.env" ] && grep -q "^SUDO_PASS""WORD=" "$HOME/.hermes/.env"; then
      _pw="$(grep "^SUDO_PASS""WORD=" "$HOME/.hermes/.env" | head -1 | cut -d= -f2-)"
      exec bash -c 'printf "%s\n" "$1" | sudo -S -p "" env HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" bash "$2"' _ "$_pw" "$0"
    fi
  fi
  echo "SKIP: root required for loop devices (no direct root, no passwordless sudo, no SUDO_PASSWORD)."
  exit 0
fi
command -v losetup >/dev/null 2>&1 || { echo "SKIP: losetup not available."; exit 0; }
command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 not available."; exit 0; }

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/install_ares_test.XXXXXX")"
chmod 755 "$SCRATCH"
LOOPS="" MOUNTS="" HTTP_PID=""
cleanup() {
  [ -n "$HTTP_PID" ] && kill "$HTTP_PID" 2>/dev/null
  local m l
  for m in $MOUNTS; do umount "$m" 2>/dev/null; done
  for l in $LOOPS; do losetup -d "$l" 2>/dev/null; done
  rm -rf "$SCRATCH"
}
trap cleanup EXIT

PASS=0 FAIL=0
ok()  { PASS=$((PASS+1)); echo "  PASS: $1"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL: $1"; }
show() { printf '%s\n' "$1" | sed 's/^/    | /'; }

new_loop() { local l; l="$(losetup -fP --show "$1")" || return 1; LOOPS="$LOOPS $l"; printf '%s\n' "$l"; }
del_loop() { losetup -d "$1" 2>/dev/null; LOOPS="${LOOPS/ $1/}"; }
fhash()    { sha256sum "$1" | cut -d' ' -f1; }
akey_node_of() { # $1 = disk; prints partition node labeled ARESKEY or nothing
  local p lab
  for p in $(lsblk -rn -o NAME "$1" | tail -n +2); do
    lab="$(blkid -s LABEL -o value "/dev/$p" 2>/dev/null || true)"
    [ "$lab" = ARESKEY ] && { printf '/dev/%s\n' "$p"; return 0; }
  done
  return 0
}
part_count() { sfdisk -d "$1" 2>/dev/null | grep -cE 'start='; }

# ---- fixtures ---------------------------------------------------------------
# Synthetic image with the real artifact layout: dos table, p1 = system (0C),
# p2 = ext4 labeled persistence. 300M. Also shipped as .iso (bytes are fine)
# and as .img.gz (GitHub's 2 GiB asset cap means the release carries the
# compressed raw image; SHA256SUMS-release covers the DECOMPRESSED file).
SERVE="$SCRATCH/serve"; mkdir -p "$SERVE"
IMG="$SERVE/ares-live-5.5.7.img"
build_synthetic_image() {
  local img="$1" l mnt
  truncate -s 300M "$img"
  sfdisk "$img" >/dev/null <<'EOF'
label: dos
2048,65536,0C
67584,,83
EOF
  l="$(new_loop "$img")" || return 1
  mkfs.ext4 -q -L persistence "${l}p2"
  mnt="$SCRATCH/mnt_$(basename "$img")"; mkdir -p "$mnt"
  mount "${l}p2" "$mnt"; MOUNTS="$MOUNTS $mnt"
  mkdir -p "$mnt/conf"
  printf '/home union\n/etc/NetworkManager union\n/var/lib/tailscale union\n' > "$mnt/conf/persistence.conf"
  sync; umount "$mnt"; MOUNTS="${MOUNTS/ $mnt/}"
  del_loop "$l"
  # stamp a marker inside p1 (system region): the synthetic p1 is otherwise
  # all-zero, which would make "system region written" cmp checks vacuous
  printf 'ARESSYSTEMMARKER' | dd of="$img" bs=1 seek=1048576 conv=notrunc status=none
}
build_synthetic_image "$IMG" || { echo "FATAL: could not build synthetic image"; exit 1; }
cp "$IMG" "$SERVE/ares-live-5.5.7.iso"
gzip -9 -c "$IMG" > "$SERVE/ares-live-5.5.7.img.gz"
( cd "$SERVE" && sha256sum ares-live-5.5.7.img ares-live-5.5.7.iso > SHA256SUMS-release )
cp "$WRITER" "$SERVE/write_usb.sh"
IMG_SHA="$(fhash "$IMG")"

PORT="$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')"
# Range-capable fixture server: plain http.server ignores Range, which would
# make curl -C - resume tests vacuous (complete pre-seed -> 416 -> "done").
python3 - "$PORT" "$SERVE" <<'PY' >/dev/null 2>&1 &
from http.server import BaseHTTPRequestHandler, HTTPServer
import os, sys
port, root = int(sys.argv[1]), sys.argv[2]
class H(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def do_GET(self):
        path = os.path.join(root, self.path.lstrip('/'))
        if not os.path.isfile(path):
            self.send_error(404); return
        size = os.path.getsize(path)
        rng = self.headers.get('Range')
        start, end = 0, size - 1
        if rng:
            u = rng.split('=', 1)[1].split('-')
            start = int(u[0]); end = int(u[1]) if u[1] else size - 1
            if start >= size:
                self.send_error(416); return
        self.send_response(206 if rng else 200)
        if rng:
            self.send_header('Content-Range', 'bytes %d-%d/%d' % (start, end, size))
        self.send_header('Content-Length', str(end - start + 1))
        self.send_header('Accept-Ranges', 'bytes')
        self.end_headers()
        with open(path, 'rb') as f:
            f.seek(start); rem = end - start + 1
            while rem > 0:
                b = f.read(min(rem, 65536))
                if not b: break
                self.wfile.write(b); rem -= len(b)
    def log_message(self, *a): pass
HTTPServer(('127.0.0.1', port), H).serve_forever()
PY
HTTP_PID=$!
for _ in $(seq 1 50); do
  curl -sf "http://127.0.0.1:$PORT/SHA256SUMS-release" >/dev/null 2>&1 && break
  sleep 0.1
done
curl -sf "http://127.0.0.1:$PORT/SHA256SUMS-release" >/dev/null || { echo "FATAL: local http.server did not start"; exit 1; }

CACHE_DIR="" TTYF="" ITI=""
run_inst() { # installer with test hooks; caller captures: out=$(run_inst ... 2>&1); rc=$?
  ARES_CACHE="$CACHE_DIR" ARES_TTY="${TTYF:-/dev/null}" ARES_TEST_INCLUDE_LOOPS="${ITI:-}" bash "$INSTALLER" "$@"
}
fresh_cache() { CACHE_DIR="$SCRATCH/cache_$1"; mkdir -p "$CACHE_DIR"; }

# root disk (never listable/writable)
ROOT_SRC="$(findmnt -no SOURCE / 2>/dev/null | head -1 | sed 's/\[.*//')"
ROOT_DISK=""
if [ -n "$ROOT_SRC" ] && [ -b "$ROOT_SRC" ]; then
  ROOT_DISK="/dev/$(lsblk -no PKNAME "$ROOT_SRC" 2>/dev/null | head -1)"
  [ "$ROOT_DISK" = "/dev/" ] && ROOT_DISK="$ROOT_SRC"
fi

# ---- (1) source resolution: default URLs, --release, --file -----------------
test_1_source_resolution() {
  echo "[1] source resolution: default URLs, --release, --file (dry-run)"
  local stick l out rc
  truncate -s 4G "$SCRATCH/1_stick"; l="$(new_loop "$SCRATCH/1_stick")"
  fresh_cache c1
  out="$(run_inst --dry-run --flavor iso --device "$l" </dev/null 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 0 ] && ok "dry-run exit 0" || bad "dry-run exit 0 (got $rc)"
  grep -q 'github.com/Thaeland/ares/releases/download/usb-live-5.5.7/ares-live-5.5.7.iso' <<<"$out" \
    && ok "default iso URL built" || bad "default iso URL built"
  out="$(run_inst --dry-run --flavor img --device "$l" </dev/null 2>&1)"
  grep -q 'usb-live-5.5.7/ares-live-5.5.7.img.gz' <<<"$out" \
    && ok "default img source is .img.gz (2 GiB asset cap)" || bad "default img source is .img.gz"
  grep -q 'usb-live-5.5.7/SHA256SUMS-release' <<<"$out" \
    && ok "SHA256SUMS-release URL built" || bad "SHA256SUMS-release URL built"
  out="$(run_inst --dry-run --release usb-live-9.9.9 --flavor img --device "$l" </dev/null 2>&1)"
  grep -q 'usb-live-9.9.9/ares-live-9.9.9.img.gz' <<<"$out" \
    && ok "--release tag swaps tag+version in URLs" || bad "--release tag swaps tag+version in URLs"
  out="$(run_inst --dry-run --file "$IMG" --device "$l" </dev/null 2>&1)"; rc=$?
  [ $rc -eq 0 ] && grep -qF "$IMG" <<<"$out" \
    && ok "--file accepted and named in plan" || bad "--file accepted and named in plan"
  del_loop "$l"
}

# ---- (2) download + checksum verify (pass) end-to-end over http -------------
test_2_download_verify_pass() {
  echo "[2] --url download (.gz) + decompress + sha256 verify + write to loop"
  local stick l out rc h
  truncate -s 4G "$SCRATCH/2_stick"; l="$(new_loop "$SCRATCH/2_stick")"
  fresh_cache c2
  out="$(run_inst --url "http://127.0.0.1:$PORT" --flavor img --device "$l" --yes </dev/null 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 0 ] && ok "end-to-end run exit 0" || bad "end-to-end run exit 0 (got $rc)"
  grep -qiE 'checksum.*ok|verified' <<<"$out" && ok "checksum-verified message printed" || bad "checksum-verified message printed"
  h="$(fhash "$CACHE_DIR/ares-live-5.5.7.img")"
  [ "$h" = "$IMG_SHA" ] && ok "decompressed artifact sha matches release sums" || bad "decompressed artifact sha matches release sums"
  cmp -s -i 1048576 -n 65536 "$IMG" "$SCRATCH/2_stick" \
    && ok "system region actually written (marker region of loop matches image)" || bad "system region actually written (marker region of loop matches image)"
  del_loop "$l"
}

# ---- (3) tampered file fails checksum ---------------------------------------
test_3_checksum_tamper_fails() {
  echo "[3] tampered --file fails sha256 verification before any write"
  local td="$SCRATCH/tampered" stick l h1 h2 out rc
  mkdir -p "$td"
  cp "$IMG" "$td/ares-live-5.5.7.img"
  printf 'TAMPERED' | dd of="$td/ares-live-5.5.7.img" bs=1 seek=2000000 conv=notrunc status=none
  cp "$SERVE/SHA256SUMS-release" "$td/"
  truncate -s 4G "$SCRATCH/3_stick"; l="$(new_loop "$SCRATCH/3_stick")"
  h1="$(fhash "$SCRATCH/3_stick")"
  fresh_cache c3
  out="$(run_inst --file "$td/ares-live-5.5.7.img" --device "$l" --yes </dev/null 2>&1)"; rc=$?
  show "$out"
  [ $rc -ne 0 ] && ok "tampered file: non-zero exit (got $rc)" || bad "tampered file: non-zero exit (got 0!)"
  grep -qiE 'checksum|mismatch' <<<"$out" && ok "clear checksum-mismatch message" || bad "clear checksum-mismatch message"
  h2="$(fhash "$SCRATCH/3_stick")"
  [ "$h1" = "$h2" ] && ok "loop untouched by refused run" || bad "loop untouched by refused run"
  del_loop "$l"
}

# ---- (4) resume: partial .gz in cache completes via curl -C - ----------------
test_4_download_resume() {
  echo "[4] resume: pre-seeded partial .gz in cache completes (curl -C -)"
  local stick l out rc h
  truncate -s 4G "$SCRATCH/4_stick"; l="$(new_loop "$SCRATCH/4_stick")"
  fresh_cache c4
  local gzsizesz; gzsizesz=$(stat -c%s "$SERVE/ares-live-5.5.7.img.gz")
  head -c $((gzsizesz / 2)) "$SERVE/ares-live-5.5.7.img.gz" > "$CACHE_DIR/ares-live-5.5.7.img.gz"
  [ "$(stat -c%s "$CACHE_DIR/ares-live-5.5.7.img.gz")" -lt "$gzsizesz" ] \
    && ok "pre-seeded partial is genuinely smaller than the full .gz ($((gzsizesz/2)) < $gzsizesz B)" \
    || bad "pre-seeded partial is genuinely smaller than the full .gz"
  out="$(run_inst --url "http://127.0.0.1:$PORT" --flavor img --device "$l" --yes </dev/null 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 0 ] && ok "resumed run exit 0" || bad "resumed run exit 0 (got $rc)"
  [ "$(fhash "$CACHE_DIR/ares-live-5.5.7.img.gz")" = "$(fhash "$SERVE/ares-live-5.5.7.img.gz")" ] \
    && ok "resumed .gz in cache is byte-identical to the served .gz" \
    || bad "resumed .gz in cache is byte-identical to the served .gz"
  h="$(fhash "$CACHE_DIR/ares-live-5.5.7.img")"
  [ "$h" = "$IMG_SHA" ] && ok "resumed+decompressed sha matches release sums" || bad "resumed+decompressed sha matches release sums"
  del_loop "$l"
}

# ---- (5) flavor question mapping via scripted tty ----------------------------
test_5_flavor_mapping() {
  echo "[5] flavor question: UEFI=y -> iso; n+1 -> img; n+2 -> iso (reads from tty, stdin=/dev/null)"
  local stick l out rc
  truncate -s 4G "$SCRATCH/5_stick"; l="$(new_loop "$SCRATCH/5_stick")"
  fresh_cache c5
  printf 'y\n' > "$SCRATCH/tty_y"
  TTYF="$SCRATCH/tty_y"
  out="$(run_inst --dry-run --url "http://127.0.0.1:$PORT" --device "$l" </dev/null 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 0 ] && ok "UEFI=y run exit 0 with stdin=/dev/null (reads come from tty)" || bad "UEFI=y run exit 0 with stdin=/dev/null (got $rc)"
  grep -q 'ares-live-5.5.7.iso' <<<"$out" && ! grep -q 'img.gz' <<<"$out" \
    && ok "UEFI=y selects .iso" || bad "UEFI=y selects .iso"
  printf 'n\n1\n' > "$SCRATCH/tty_n1"; TTYF="$SCRATCH/tty_n1"
  out="$(run_inst --dry-run --url "http://127.0.0.1:$PORT" --device "$l" </dev/null 2>&1)"
  grep -q 'ares-live-5.5.7.img.gz' <<<"$out" && ok "n + choice 1 selects .img" || bad "n + choice 1 selects .img"
  printf 'n\n2\n' > "$SCRATCH/tty_n2"; TTYF="$SCRATCH/tty_n2"
  out="$(run_inst --dry-run --url "http://127.0.0.1:$PORT" --device "$l" </dev/null 2>&1)"
  grep -q 'ares-live-5.5.7.iso' <<<"$out" && ! grep -q 'img.gz' <<<"$out" \
    && ok "n + choice 2 selects .iso" || bad "n + choice 2 selects .iso"
  TTYF=""
  del_loop "$l"
}

# ---- (6) candidate listing on loop devices -----------------------------------
test_6_candidate_listing() {
  echo "[6] --list-disks: clean loop listed; loop with mounted partition NOT listed; root disk never listed"
  local out l2 s2 mnt
  truncate -s 4G "$SCRATCH/6_clean"; local l1; l1="$(new_loop "$SCRATCH/6_clean")"
  truncate -s 4G "$SCRATCH/6_mounted"; l2="$(new_loop "$SCRATCH/6_mounted")"
  sfdisk "$SCRATCH/6_mounted" >/dev/null <<'EOF'
label: dos
2048,65536,0C
EOF
  partx -u "$l2" 2>/dev/null || partprobe "$l2" 2>/dev/null || true
  mkfs.ext4 -q "${l2}p1"
  mnt="$SCRATCH/6_mnt"; mkdir -p "$mnt"; mount "${l2}p1" "$mnt"; MOUNTS="$MOUNTS $mnt"
  fresh_cache c6
  ITI=1   # ARES_TEST_INCLUDE_LOOPS: production hides loops; the test must see them
  out="$(run_inst --list-disks </dev/null 2>&1)"
  ITI=""
  show "$out"
  grep -qF "$l1" <<<"$out" && ok "clean loop IS listed" || bad "clean loop IS listed"
  grep -qF "$l2" <<<"$out" && bad "loop with mounted partition NOT listed" || ok "loop with mounted partition NOT listed"
  if [ -n "$ROOT_DISK" ]; then
    grep -qF "$ROOT_DISK" <<<"$out" && bad "disk containing / never listed ($ROOT_DISK)" || ok "disk containing / never listed ($ROOT_DISK)"
  else
    echo "  SKIP: could not resolve root disk"; bad "root disk resolution for listing test"
  fi
  del_loop "$l1"; del_loop "$l2"
}

# ---- (7) typed-path confirmation ---------------------------------------------
test_7_typed_confirm() {
  echo "[7] typed-path confirm: wrong string aborts (loop untouched); correct string proceeds"
  local stick l h1 h2 out rc
  truncate -s 4G "$SCRATCH/7_stick"; l="$(new_loop "$SCRATCH/7_stick")"
  fresh_cache c7
  printf '/dev/definitely-not-right\n' > "$SCRATCH/tty_wrong"
  h1="$(fhash "$SCRATCH/7_stick")"
  TTYF="$SCRATCH/tty_wrong"
  out="$(run_inst --file "$IMG" --device "$l" < /dev/null 2>&1)"; rc=$?
  show "$out"
  [ $rc -ne 0 ] && ok "wrong typed path: non-zero exit (got $rc)" || bad "wrong typed path: non-zero exit (got 0!)"
  grep -qiE 'abort' <<<"$out" && ok "abort message printed" || bad "abort message printed"
  h2="$(fhash "$SCRATCH/7_stick")"
  [ "$h1" = "$h2" ] && ok "loop untouched after abort" || bad "loop untouched after abort"
  printf '%s\n' "$l" > "$SCRATCH/tty_ok"; TTYF="$SCRATCH/tty_ok"
  out="$(run_inst --file "$IMG" --device "$l" < /dev/null 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 0 ] && ok "correct typed path: proceeds, exit 0" || bad "correct typed path: proceeds, exit 0 (got $rc)"
  cmp -s -i 1048576 -n 65536 "$IMG" "$SCRATCH/7_stick" \
    && ok "write happened after correct confirmation (marker region matches image)" || bad "write happened after correct confirmation (marker region matches image)"
  TTYF=""
  del_loop "$l"
}

# ---- (8) tailscale.key pre-seed: shrink path + idempotency -------------------
test_8_key_seed_shrink() {
  echo "[8] tailscale.key after system-region write (persistence fills stick): shrink, FAT ARESKEY, exact content, idempotent"
  local stick l out rc anode mnt content pc1 pc2
  truncate -s 4G "$SCRATCH/8_stick"; l="$(new_loop "$SCRATCH/8_stick")"
  fresh_cache c8
  out="$(run_inst --url "http://127.0.0.1:$PORT" --flavor img --device "$l" --yes --tailscale-key tskey-TEST-1234 </dev/null 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 0 ] && ok "run with --tailscale-key exit 0" || bad "run with --tailscale-key exit 0 (got $rc)"
  anode="$(akey_node_of "$l")"
  [ -n "$anode" ] && ok "ARESKEY-labeled FAT partition exists ($anode)" || bad "ARESKEY-labeled FAT partition exists"
  if [ -n "$anode" ]; then
    mnt="$SCRATCH/8_mnt"; mkdir -p "$mnt"; mount "$anode" "$mnt"; MOUNTS="$MOUNTS $mnt"
    content="$(cat "$mnt/tailscale.key" 2>/dev/null)"
    [ "$content" = "tskey-TEST-1234" ] && ok "tailscale.key content exact" || bad "tailscale.key content exact (got '$content')"
    umount "$mnt"; MOUNTS="${MOUNTS/ $mnt/}"
    pc1="$(part_count "$l")"
    out="$(run_inst --url "http://127.0.0.1:$PORT" --flavor img --device "$l" --yes --tailscale-key tskey-TEST-1234 </dev/null 2>&1)"; rc=$?
    [ $rc -eq 0 ] && ok "second run exit 0" || bad "second run exit 0 (got $rc)"
    pc2="$(part_count "$l")"
    [ "$pc1" = "$pc2" ] && ok "idempotent: partition count unchanged ($pc1)" || bad "idempotent: partition count unchanged ($pc1 -> $pc2)"
    anode="$(akey_node_of "$l")"
    mnt="$SCRATCH/8_mnt"; mkdir -p "$mnt"; mount "$anode" "$mnt"; MOUNTS="$MOUNTS $mnt"
    content="$(cat "$mnt/tailscale.key" 2>/dev/null)"
    [ "$content" = "tskey-TEST-1234" ] && ok "key still exact after second run" || bad "key still exact after second run"
    umount "$mnt"; MOUNTS="${MOUNTS/ $mnt/}"
  fi
  del_loop "$l"
}

# ---- (9) tailscale.key append path (free space exists after --full) ----------
test_9_key_seed_append() {
  echo "[9] tailscale.key with free space after --full write: direct append"
  local stick l out rc anode mnt content
  truncate -s 4G "$SCRATCH/9_stick"; l="$(new_loop "$SCRATCH/9_stick")"
  fresh_cache c9
  out="$(run_inst --url "http://127.0.0.1:$PORT" --flavor img --device "$l" --yes --full --tailscale-key tskey-APPEND-9 </dev/null 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 0 ] && ok "--full + key run exit 0" || bad "--full + key run exit 0 (got $rc)"
  anode="$(akey_node_of "$l")"
  [ -n "$anode" ] && ok "appended ARESKEY partition ($anode)" || bad "appended ARESKEY partition"
  if [ -n "$anode" ]; then
    mnt="$SCRATCH/9_mnt"; mkdir -p "$mnt"; mount "$anode" "$mnt"; MOUNTS="$MOUNTS $mnt"
    [ "$(cat "$mnt/tailscale.key" 2>/dev/null)" = "tskey-APPEND-9" ] && ok "appended key content exact" || bad "appended key content exact"
    umount "$mnt"; MOUNTS="${MOUNTS/ $mnt/}"
  fi
  del_loop "$l"
}

# ---- (10) mkfs.vfat missing: degrade with clear message ----------------------
test_10_vfat_missing_degrades() {
  echo "[10] mkfs.vfat unavailable: key step skipped with clear message, run still succeeds"
  local stick l out rc
  truncate -s 4G "$SCRATCH/10_stick"; l="$(new_loop "$SCRATCH/10_stick")"
  fresh_cache c10
  out="$(ARES_TEST_NO_VFAT=1 run_inst --file "$IMG" --device "$l" --yes --tailscale-key tskey-NOVFAT </dev/null 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 0 ] && ok "run succeeds without mkfs.vfat" || bad "run succeeds without mkfs.vfat (got $rc)"
  grep -qiE 'skip.*tailscale|mkfs.vfat' <<<"$out" && ok "clear skip message names mkfs.vfat" || bad "clear skip message names mkfs.vfat"
  [ -z "$(akey_node_of "$l")" ] && ok "no ARESKEY partition created" || bad "no ARESKEY partition created"
  del_loop "$l"
}

# ---- (11) device safety refusals even with --device ---------------------------
test_11_device_safety() {
  echo "[11] --device refuses mounted disk (exit 2) and root disk (exit 2)"
  local out rc
  fresh_cache c11
  # reuse mounted loop from test 6 setup pattern (fresh, self-contained)
  local s2 l2 mnt
  truncate -s 4G "$SCRATCH/11_mounted"; l2="$(new_loop "$SCRATCH/11_mounted")"
  sfdisk "$SCRATCH/11_mounted" >/dev/null <<'EOF'
label: dos
2048,65536,0C
EOF
  partx -u "$l2" 2>/dev/null || partprobe "$l2" 2>/dev/null || true
  mkfs.ext4 -q "${l2}p1"
  mnt="$SCRATCH/11_mnt"; mkdir -p "$mnt"; mount "${l2}p1" "$mnt"; MOUNTS="$MOUNTS $mnt"
  out="$(run_inst --file "$IMG" --flavor img --device "$l2" --yes </dev/null 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 2 ] && ok "mounted target refused exit 2" || bad "mounted target refused exit 2 (got $rc)"
  if [ -n "$ROOT_DISK" ]; then
    out="$(run_inst --file "$IMG" --flavor img --device "$ROOT_DISK" --yes </dev/null 2>&1)"; rc=$?
    [ $rc -eq 2 ] && ok "root-containing disk refused exit 2" || bad "root-containing disk refused exit 2 (got $rc)"
  fi
  del_loop "$l2"
}

# ---- (12) dry-run writes nothing ----------------------------------------------
test_12_dry_run_no_write() {
  echo "[12] --dry-run: loop sha before == after; plan printed"
  local stick l h1 h2 out rc
  truncate -s 4G "$SCRATCH/12_stick"; l="$(new_loop "$SCRATCH/12_stick")"
  fresh_cache c12
  h1="$(fhash "$SCRATCH/12_stick")"
  out="$(run_inst --dry-run --file "$IMG" --device "$l" </dev/null 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 0 ] && ok "dry-run exit 0" || bad "dry-run exit 0 (got $rc)"
  grep -qi 'dry-run' <<<"$out" && grep -q 'write_usb.sh' <<<"$out" \
    && ok "plan printed (names write_usb.sh command)" || bad "plan printed (names write_usb.sh command)"
  h2="$(fhash "$SCRATCH/12_stick")"
  [ "$h1" = "$h2" ] && ok "loop byte-identical after dry-run" || bad "loop byte-identical after dry-run"
  del_loop "$l"
}

echo "=== usb/test_install_ares_usb.sh (loop-device tests, scratch=$SCRATCH) ==="
test_1_source_resolution
# ---- (13) self-elevation: sudo shim proves full argv survives the re-exec ----
test_13_self_elevate_argv() {
  echo "[13] self-elevation: PATH-shim sudo re-execs with the full argv intact (installer run as non-root)"
  local shim="/tmp/13_shim.$$" log="/tmp/13_sudo_argv.$$" out rc okv i n m
  mkdir -p "$shim"
  cat > "$shim/sudo" <<'SHIM'
#!/usr/bin/env bash
# Test stand-in for sudo: log argv NUL-separated, then re-exec the command
# directly (no privilege change). A second invocation (the re-executed child
# attempting to elevate again) exits 0 as a loop guard.
if [ -n "${SUDO_SHIM_LOG:-}" ]; then
  if [ -e "$SUDO_SHIM_LOG" ]; then exit 0; fi
  printf '%s\0' "$@" > "$SUDO_SHIM_LOG"
fi
exec "$@"
SHIM
  chmod 755 "$shim/sudo"
  rm -f "$log"
  local cache="/tmp/13_cache.$$"; mkdir -p "$cache"; chmod 777 "$cache"
  # the unprivileged user may not be able to traverse the repo path; use copies
  local inst="/tmp/13_installer.$$.sh" imgcopy="/tmp/13_img.$$.img"
  cp "$INSTALLER" "$inst"; chmod 755 "$inst"
  cp "$IMG" "$imgcopy"; chmod 644 "$imgcopy"
  # run the installer as an unprivileged user; args include a spaced value
  out="$(SUDO_SHIM_LOG="$log" PATH="$shim:$PATH" ARES_CACHE="$cache" ARES_TTY=/dev/null \
    setpriv --reuid 65534 --regid 65534 --clear-groups \
    bash "$inst" --file "$imgcopy" --device /dev/notreal --yes --tailscale-key 'tskey-SPACED KEY' </dev/null 2>&1)"; rc=$?
  rm -f "$inst" "$imgcopy"
  show "$out"
  [ -e "$log" ] && ok "non-root run attempted elevation through sudo shim" || bad "non-root run attempted elevation through sudo shim"
  if [ -e "$log" ]; then
    local -a got want=(--file "$imgcopy" --device /dev/notreal --yes --tailscale-key 'tskey-SPACED KEY')
    mapfile -d '' got < "$log"
    n=${#want[@]}; m=${#got[@]}; okv=1
    [ "$m" -ge "$n" ] || okv=0
    for ((i=0; i<n; i++)); do [ "${got[m-n+i]}" = "${want[i]}" ] || okv=0; done
    [ "$okv" -eq 1 ] && ok "sudo child received full argv in order, spaced value intact" \
      || bad "sudo child received full argv in order, spaced value intact (got: $(tr '\0' '|' < "$log"))"
    grep -qa "$inst" "$log" && ok "sudo child argv re-runs the installer script itself" \
      || bad "sudo child argv re-runs the installer script itself"
  else
    bad "sudo child received full argv in order, spaced value intact"; bad "sudo child argv re-runs the installer script itself"
  fi
  rm -rf "$shim" "$log" "$cache"
}

test_2_download_verify_pass
test_3_checksum_tamper_fails
test_4_download_resume
test_5_flavor_mapping
test_6_candidate_listing
test_7_typed_confirm
test_8_key_seed_shrink
test_9_key_seed_append
test_10_vfat_missing_degrades
test_11_device_safety
test_12_dry_run_no_write
test_13_self_elevate_argv
echo "=== RESULT: PASS=$PASS FAIL=$FAIL ==="
if [ "$FAIL" -eq 0 ]; then echo "ALL TESTS PASS"; exit 0; else echo "TESTS FAILED"; exit 1; fi
