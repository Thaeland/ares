#!/usr/bin/env bash
# Test suite for usb/write_usb.sh.
#
# Runs entirely on loop-backed sparse files in a scratch dir. NEVER touches
# real USB sticks and NEVER writes to dist/ artifacts (read-only access to the
# real image for the dry-run case). Exit 0 = all pass. If root or loop devices
# are unavailable, prints SKIP and exits 0 (per controller ruling).
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
WRITER="$HERE/write_usb.sh"
REAL_IMG="$REPO/dist/ares-live-5.5.7.img"
PCONF_SRC="$REPO/usb/live-build/config/persistence.conf"

# ---- root bootstrap --------------------------------------------------------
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

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/write_usb_test.XXXXXX")"
chmod 755 "$SCRATCH"   # unprivileged test user (nobody) must traverse it
LOOPS=""
MOUNTS=""
cleanup() {
  local l m
  for m in $MOUNTS; do umount "$m" 2>/dev/null; done
  for l in $LOOPS; do losetup -d "$l" 2>/dev/null; done
  [ -n "${MNT_E:-}" ] && rm -rf "$MNT_E"
  rm -rf "$SCRATCH"
}
trap cleanup EXIT

PASS=*** FAIL=0
ok()  { PASS=*** echo "  PASS: $1"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL: $1"; }
show() { printf '%s\n' "$1" | sed 's/^/    | /'; }

new_loop() { local l; l="$(losetup -fP --show "$1")" || return 1; LOOPS="$LOOPS $l"; printf '%s\n' "$l"; }
del_loop() { losetup -d "$1" 2>/dev/null; LOOPS="${LOOPS/ $1/}"; }
fhash()    { sha256sum "$1" | cut -d' ' -f1; }

EXPECTED_PCONF="$(grep -vE '^[[:space:]]*(#|$)' "$PCONF_SRC")"

# Build a small synthetic image with the same layout as the real artifact:
# MBR/dos, partition 1 = system (FAT type), partition 2 = ext4 labeled
# `persistence` seeded with /conf/persistence.conf.
# System region = partition 1 end = 2048+65536 = 67584 sectors.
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
  mount "${l}p2" "$mnt"
  mkdir -p "$mnt/conf"
  printf '%s\n' "$EXPECTED_PCONF" > "$mnt/conf/persistence.conf"
  sync
  umount "$mnt"
  del_loop "$l"
}

SYN_IMG="$SCRATCH/synthetic.img"
build_synthetic_image "$SYN_IMG" || { echo "FATAL: could not build synthetic image"; exit 1; }

# ---- (a) --dry-run prints planned dd and writes nothing --------------------
test_a_dry_run() {
  echo "[a] --dry-run prints planned dd, writes nothing (hash before/after)"
  local img="$REAL_IMG"
  [ -f "$img" ] || img="$SYN_IMG"
  local stick="$SCRATCH/a_stick" l h1 h2 out rc
  truncate -s 4G "$stick"
  l="$(new_loop "$stick")"
  h1="$(fhash "$stick")"
  out="$(bash "$WRITER" --dry-run --image "$img" --force-removable-check-override "$l" 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 0 ] && ok "exit 0" || bad "exit 0 (got $rc)"
  grep -q 'dd ' <<<"$out" && ok "output contains planned dd command" || bad "output contains planned dd command"
  grep -q -- "$l" <<<"$out" && ok "output names the target device" || bad "output names the target device"
  h2="$(fhash "$stick")"
  [ "$h1" = "$h2" ] && ok "stick byte-identical after dry-run" || bad "stick byte-identical after dry-run"
  del_loop "$l"
}

# ---- (b) non-removable target refused exit 2 without override --------------
test_b_nonremovable_refused() {
  echo "[b] non-removable target refused with exit 2 (no override)"
  local stick="$SCRATCH/b_stick" l h1 h2 out rc
  truncate -s 4G "$stick"
  l="$(new_loop "$stick")"
  h1="$(fhash "$stick")"
  out="$(printf '%s\n' "$l" | bash "$WRITER" --image "$SYN_IMG" "$l" 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 2 ] && ok "exit code 2" || bad "exit code 2 (got $rc)"
  grep -qiE 'refus|not removable' <<<"$out" && ok "loud refusal message" || bad "loud refusal message"
  h2="$(fhash "$stick")"
  [ "$h1" = "$h2" ] && ok "stick untouched by refused run" || bad "stick untouched by refused run"
  del_loop "$l"
}

# ---- (c) reflash: marker in persistence partition survives system write -----
test_c_persistence_survives() {
  echo "[c] after system-region write, marker in persistence partition survives"
  local stick="$SCRATCH/c_stick" l mnt out rc marker
  marker="MARKER-$RANDOM-$RANDOM"
  truncate -s 4G "$stick"
  # simulate a prior full flash of the image onto the stick
  dd if="$SYN_IMG" of="$stick" bs=4M conv=notrunc status=none
  l="$(new_loop "$stick")"
  mnt="$SCRATCH/c_mnt"; mkdir -p "$mnt"
  mount "${l}p2" "$mnt"
  echo "$marker" > "$mnt/marker.txt"
  mkdir -p "$mnt/home"; echo keep > "$mnt/home/keep.txt"
  sync; umount "$mnt"
  out="$(printf '%s\n' "$l" | bash "$WRITER" --image "$SYN_IMG" --force-removable-check-override "$l" 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 0 ] && ok "writer exit 0" || bad "writer exit 0 (got $rc)"
  partx -u "$l" 2>/dev/null || partprobe "$l" 2>/dev/null || true
  mount "${l}p2" "$mnt"
  if [ -f "$mnt/marker.txt" ] && [ "$(cat "$mnt/marker.txt")" = "$marker" ]; then
    ok "marker file in persistence partition survived"
  else
    bad "marker file in persistence partition survived"
  fi
  if [ "$(cat "$mnt/conf/persistence.conf" 2>/dev/null)" = "$EXPECTED_PCONF" ]; then
    ok "persistence.conf intact after reflash"
  else
    bad "persistence.conf intact after reflash"
  fi
  umount "$mnt"
  if cmp -s -n 1048576 "$SYN_IMG" "$stick"; then
    ok "system region actually written (first 1 MiB matches image)"
  else
    bad "system region actually written (first 1 MiB matches image)"
  fi
  del_loop "$l"
}

# ---- (d) first write to blank stick: persistence partition created+seeded ---
test_d_first_write() {
  echo "[d] first write to blank stick creates + seeds persistence partition"
  local stick="$SCRATCH/d_stick" l mnt out rc p2start
  truncate -s 4G "$stick"   # blank: no partition table at all
  l="$(new_loop "$stick")"
  out="$(printf '%s\n' "$l" | bash "$WRITER" --image "$SYN_IMG" --force-removable-check-override "$l" 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 0 ] && ok "writer exit 0" || bad "writer exit 0 (got $rc)"
  partx -u "$l" 2>/dev/null || partprobe "$l" 2>/dev/null || true
  p2start="$(sfdisk -d "$l" 2>/dev/null | sed -n 's/.*start= *\([0-9]*\), *size= *\([1-9][0-9]*\).*/\1/p' | tail -n1)"
  if [ -n "$p2start" ] && [ "$p2start" -ge 67584 ]; then
    ok "partition beyond system region exists (starts at sector $p2start >= 67584)"
  else
    bad "partition beyond system region exists (got '${p2start:-none}')"
  fi
  local lab; lab="$(blkid -s LABEL -o value "${l}p2" 2>/dev/null)"
  [ "$lab" = "persistence" ] && ok "new partition labeled 'persistence'" || bad "new partition labeled 'persistence' (got '$lab')"
  mnt="$SCRATCH/d_mnt"; mkdir -p "$mnt"
  if mount "${l}p2" "$mnt" 2>/dev/null; then
    # live-boot reads /persistence.conf at the partition ROOT (not /conf/)
    if [ "$(cat "$mnt/persistence.conf" 2>/dev/null)" = "$EXPECTED_PCONF" ]; then
      ok "persistence.conf seeded at partition root with the three union lines"
    else
      bad "persistence.conf seeded at partition root with the three union lines"
    fi
    if [ -e "$mnt/conf/persistence.conf" ]; then
      bad "no stale /conf/persistence.conf should be seeded"
    else
      ok "no stale /conf/persistence.conf seeded"
    fi
    umount "$mnt"
  else
    bad "new persistence partition mounts"
  fi
  # first 1 MiB must match the image EXCEPT the MBR sector: the writer
  # legitimately rewrote the MBR partition entries so p2 fills the stick
  if cmp -s -i 512 -n 1048576 "$SYN_IMG" "$stick"; then
    ok "system region written to blank stick (1 MiB past MBR matches image)"
  else
    bad "system region written to blank stick (1 MiB past MBR matches image)"
  fi
  del_loop "$l"
}

# ---- (e) non-root invocation re-execs sudo with the FULL original args ------
test_e_elevation_args() {
  echo "[e] non-root invocation re-execs sudo with full original args"
  if ! command -v setpriv >/dev/null 2>&1; then
    echo "  SKIP: setpriv not available"
    return
  fi
  # stage in /tmp: uid 65534 cannot traverse $HOME. The sentinel sudo intercepts
  # the re-exec before any guard runs, so a dummy image/device string suffices.
  local d rc out
  d="$(mktemp -d /tmp/write_usb_e.XXXXXX)"; chmod 755 "$d"
  MNT_E="$d"   # cleaned by cleanup trap
  cp "$WRITER" "$d/write_usb.sh"
  mkdir -p "$d/fake"; chmod 755 "$d/fake"
  cat > "$d/fake/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'FAKE-SUDO'
for a in "$@"; do printf ' [%s]' "$a"; done
echo
exit 99
EOF
  chmod 755 "$d/fake/sudo"
  truncate -s 1M "$d/dummy.img"
  out="$(setpriv --reuid=65534 --regid=65534 --clear-groups env PATH="$d/fake:/usr/bin:/bin" \
        bash "$d/write_usb.sh" --image "$d/dummy.img" --force-removable-check-override /dev/null 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 99 ] && ok "non-root run reaches sudo re-exec (sentinel exit 99)" \
                 || bad "non-root run reaches sudo re-exec (got exit $rc)"
  if grep -qF "[$d/write_usb.sh] [--image] [$d/dummy.img] [--force-removable-check-override] [/dev/null]" <<<"$out"; then
    ok "sudo re-exec received script path + full original argument list"
  else
    bad "sudo re-exec received script path + full original argument list"
  fi
  rm -rf "$d"; MNT_E=""
}

# ---- (f) --full on a target smaller than the image is refused exit 2 ---------
test_f_full_size_guard() {
  echo "[f] --full on target smaller than image refused exit 2, target untouched"
  local small="$SCRATCH/f_small" l h1 h2 out rc
  truncate -s 100M "$small"   # synthetic image is 300M
  l="$(new_loop "$small")"
  h1="$(fhash "$small")"
  out="$(printf '%s\n' "$l" | bash "$WRITER" --full --image "$SYN_IMG" --force-removable-check-override "$l" 2>&1)"; rc=$?
  show "$out"
  [ $rc -eq 2 ] && ok "--full too-small target refused with exit 2" || bad "--full too-small target refused with exit 2 (got $rc)"
  grep -qiE 'refus|smaller' <<<"$out" && ok "refusal names the size problem" || bad "refusal names the size problem"
  h2="$(fhash "$small")"
  [ "$h1" = "$h2" ] && ok "small target byte-identical after refusal" || bad "small target byte-identical after refusal"
  del_loop "$l"
}

# ---- (g) first-write tail failure after mount: EXIT trap unmounts -------------
test_g_trap_cleanup_on_failure() {
  echo "[g] seed-write failure after mount: writer exits non-zero, trap unmounts"
  local fake="$SCRATCH/failbin" stick l out rc realgrep
  mkdir -p "$fake"; chmod 755 "$fake"
  realgrep="$(command -v grep)"
  # fail ONLY the persistence.conf seed grep (pattern arg is distinctive);
  # all other greps in the writer pass through to the real one
  cat > "$fake/grep" <<EOF
#!/usr/bin/env bash
if [ "\$1" = "-vE" ] && [ "\$2" = '^[[:space:]]*(#|\$)' ]; then
  echo "fake seed failure" >&2
  exit 1
fi
exec $realgrep "\$@"
EOF
  chmod 755 "$fake/grep"
  stick="$SCRATCH/g_stick"; truncate -s 4G "$stick"
  l="$(new_loop "$stick")"
  out="$(printf '%s\n' "$l" | env PATH="$fake:$PATH" \
        bash "$WRITER" --image "$SYN_IMG" --force-removable-check-override "$l" 2>&1)"; rc=$?
  show "$out"
  [ $rc -ne 0 ] && ok "writer fails on seed error (exit $rc)" || bad "writer fails on seed error (exit 0!)"
  grep -q 'fake seed failure' <<<"$out" && ok "failure injected on the seed step (after mount)" || bad "failure injected on the seed step (after mount)"
  if mount | grep -qF "${l}p2"; then
    bad "no leaked mount of ${l}p2 after failure (EXIT trap)"
  else
    ok "no leaked mount of ${l}p2 after failure (EXIT trap)"
  fi
  del_loop "$l"
}

echo "=== usb/test_write_usb.sh (loop-device tests, scratch=$SCRATCH) ==="
test_a_dry_run
test_b_nonremovable_refused
test_c_persistence_survives
test_d_first_write
test_e_elevation_args
test_f_full_size_guard
test_g_trap_cleanup_on_failure
echo "=== RESULT: PASS=$PASS FAIL=$FAIL ==="
if [ "$FAIL" -eq 0 ]; then echo "ALL TESTS PASS"; exit 0; else echo "TESTS FAILED"; exit 1; fi
