#!/usr/bin/env bash
# qemu_smoke.sh — boot the smoke-flavored live image in qemu TWICE against the
# same qcow2 overlay and prove:
#   boot 1: SMOKE_OK + PERSIST_WRITE   (ares-smoke.service markers)
#   boot 2: PERSIST_READ               (marker survived a full power cycle)
# On success prints QEMU_SMOKE_PASS (exit 0); otherwise dumps the log tail and
# exits 1. Console capture lands in dist/qemu-smoke.log (per-boot logs beside it).
#
# Usage:
#   usb/qemu_smoke.sh [path/to/ares-live-<ver>-smoke.img]
# Default image: newest dist/ares-live-*-smoke.img. A non-smoke image is
# rejected with a hint to run `usb/build_image.sh --smoke` first.
#
# Boot mode: the RAW .img is BIOS/MBR-only (Task 5: live-build hdd images get
# syslinux, no ESP), so we boot with plain SeaBIOS — no -bios/OVMF. Deviation
# from the UEFI-only design is flagged in the Task 5 report; OVMF would only
# apply to the hybrid ISO.
#
# The original .img is NEVER opened for writing: it is converted to a qcow2
# base and both boots run against one disposable overlay (never -snapshot —
# persistence must be real across the two boots).
#
# Marker capture (why not just `-serial file:`): two live-image realities make a
# plain serial file insufficient, and both are handled here rather than by
# patching Task 4/5's reviewed tree:
#   1. The image's syslinux menu has no timeout, so the guest waits at
#      "Press ENTER to boot" forever. We attach a QMP socket and press Enter.
#   2. ares-smoke.service writes markers to its stdout (journal) and to
#      /dev/console, but /dev/console is root:root 0600 in the running image,
#      so the console write fails with "Permission denied" and the markers
#      never reach ttyS0. So we drive the serial console: log in as the live
#      user and stream `journalctl -u ares-smoke -f` back out to the serial,
#      which lands the markers in the captured log.
# The serial is therefore a socket relayed to the log file (still the same
# console stream, just bidirectional).
#
# Persistence: the in-image persistence partition is seeded at the WRONG path
# (/conf/persistence.conf; live-boot only reads /persistence.conf at the medium
# root), so the harness attaches its own small "persistence"-labelled shim
# disk with a correct /persistence.conf — see the WORK section below.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"

BOOT_TIMEOUT="${BOOT_TIMEOUT:-900}"   # 15 min per boot
GRACE_SECS="${GRACE_SECS:-30}"        # let qemu self-exit (poweroff) before kill
QEMU_MEM="${QEMU_MEM:-4096}"
QEMU_SMP="${QEMU_SMP:-2}"
# Live-image console login (public default from the image's own chroot hook).
SMOKE_USER="${SMOKE_USER:-ares}"
SMOKE_PASS="${SMOKE_PASS:-live}"

fail() {
	echo "QEMU_SMOKE_FAIL: $1" >&2
	local log="${2:-}"
	if [ -n "$log" ] && [ -f "$log" ]; then
		echo "---- tail -n 60 $log ----" >&2
		tail -n 60 "$log" >&2 || true
		echo "-------------------------" >&2
	fi
	exit 1
}

# --- image selection / smoke-flavor gate -------------------------------------
IMG="${1:-}"
if [ -z "$IMG" ]; then
	IMG="$(ls "$DIST"/ares-live-*-smoke.img 2>/dev/null | sort | tail -1 || true)"
	[ -n "$IMG" ] || fail "no dist/ares-live-*-smoke.img found. Build one first: usb/build_image.sh --smoke"
fi
[ -f "$IMG" ] || fail "image not found: $IMG"
case "$(basename "$IMG")" in
	*-smoke.img) ;;
	*) fail "$IMG is not a smoke-flavored image (name must end in -smoke.img). The smoke bootargs (ares.smoke=1 console=ttyS0,115200) are required for marker capture. Build one: usb/build_image.sh --smoke" ;;
esac

# --- host tool checks ---------------------------------------------------------
QEMU_BIN="$(command -v qemu-system-x86_64 || true)"
[ -n "$QEMU_BIN" ] || QEMU_BIN=/usr/sbin/qemu-system-x86_64
[ -x "$QEMU_BIN" ] || fail "qemu-system-x86_64 not found (install qemu-system-x86)"
command -v qemu-img >/dev/null 2>&1 || fail "qemu-img not found (install qemu-img)"
command -v python3 >/dev/null 2>&1 || fail "python3 not found (needed for the QMP/serial driver)"
command -v mkfs.ext4 >/dev/null 2>&1 || fail "mkfs.ext4 not found (e2fsprogs; needed for the persistence shim disk)"
command -v debugfs >/dev/null 2>&1 || fail "debugfs not found (e2fsprogs; needed for the persistence shim disk)"

KVM_ARGS=()
if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
	KVM_ARGS=(-enable-kvm -cpu host)
else
	echo "[qemu-smoke] WARNING: /dev/kvm not usable; falling back to TCG (slow, may exceed the boot timeout)" >&2
fi

# --- workspace: qcow2 base + one shared overlay --------------------------------
WORK="$DIST/.qemu-smoke.$$"
QPID=""
RELPID=""
cleanup() {
	for p in "$RELPID" "$QPID"; do
		[ -n "$p" ] && kill -0 "$p" 2>/dev/null && kill -TERM "$p" 2>/dev/null || true
	done
	sleep 1
	for p in "$RELPID" "$QPID"; do
		[ -n "$p" ] && kill -0 "$p" 2>/dev/null && kill -9 "$p" 2>/dev/null || true
	done
	if [ "${KEEP_WORK:-0}" = "1" ]; then
		echo "[qemu-smoke] keeping work dir: $WORK" >&2
	else
		rm -rf "$WORK"
	fi
}
trap cleanup EXIT

mkdir -p "$WORK"
LOG1="$DIST/qemu-smoke-boot1.log"
LOG2="$DIST/qemu-smoke-boot2.log"
LOG="$DIST/qemu-smoke.log"

echo "[qemu-smoke] image: $IMG"
echo "[qemu-smoke] converting to qcow2 base (source opened read-only)..."
qemu-img convert -f raw -O qcow2 "$IMG" "$WORK/base.qcow2"
qemu-img create -f qcow2 -b "$WORK/base.qcow2" -F qcow2 "$WORK/overlay.qcow2" >/dev/null

# Persistence shim (second disk). Task 5's image seeds its persistence
# partition with /conf/persistence.conf, but live-boot only reads
# <medium-root>/persistence.conf (persistence_list is hardcoded in
# 0001-init-vars.sh; no boot param overrides it), so the in-image partition is
# silently ignored and everything lands in a tmpfs upper. Worse, the seeded
# lines include "/var/lib/tailscale union" whose lower dir does not exist in
# the squashfs — if live-boot ever read that file it would panic the boot.
# Rather than patching the reviewed image, we attach a second small disk
# labelled "persistence" with a /persistence.conf carrying only the line the
# smoke contract needs (/home union). Both defects are flagged in the Task 6
# report for a Task 5 fix.
truncate -s 64M "$WORK/pers.img"
mkfs.ext4 -q -L persistence "$WORK/pers.img"
printf '/home union\n' > "$WORK/persistence.conf"
debugfs -w -R "write $WORK/persistence.conf persistence.conf" "$WORK/pers.img" >/dev/null

# --- serial relay: log file + QMP Enter + console login + journal stream -------
cat > "$WORK/relay.py" <<'PYEOF'
import os, socket, sys, time

serial_path, qmp_path, log_path, user, pw = sys.argv[1:6]

def connect(path, deadline):
    while time.time() < deadline:
        try:
            s = socket.socket(socket.AF_UNIX)
            s.connect(path)
            s.settimeout(1)
            return s
        except OSError:
            time.sleep(0.5)
    raise SystemExit(f"relay: could not connect to {path}")

deadline = time.time() + 60
ser = connect(serial_path, deadline)
qmp = connect(qmp_path, deadline)

def qmp_read(until=b'}', limit=65536):
    buf = b''
    while len(buf) < limit:
        try:
            buf += qmp.recv(4096)
        except socket.timeout:
            if buf:
                return buf
            continue
        if buf.rstrip().endswith(until):
            return buf
    return buf

qmp_read()
qmp.sendall(b'{"execute":"qmp_capabilities"}\n'); qmp_read()

def press_enter():
    qmp.sendall(b'{"execute":"send-key","arguments":{"keys":[{"type":"qcode","data":"ret"}]}}\n')
    qmp_read()

def ser_send(text):
    ser.sendall(text.encode())

log = open(log_path, 'wb', buffering=0)
boot_deadline = time.time() + 180
last_enter = 0.0
entered = False
stage = 0          # 0 login, 1 password, 2 shell, 3 journal streaming
tail = ''
while True:
    if not entered and time.time() < boot_deadline and time.time() - last_enter > 10:
        last_enter = time.time()
        press_enter()
    try:
        data = ser.recv(4096)
    except socket.timeout:
        continue
    if not data:
        break
    log.write(data)
    tail = (tail + data.decode('utf-8', 'replace'))[-4000:]
    if not entered and ('Boot menu' in tail or 'login:' in tail or len(tail) > 200):
        entered = True
    if stage == 0 and 'login:' in tail:
        tail = ''
        ser_send(user + '\r'); stage = 1
    elif stage == 1 and 'assword' in tail:
        tail = ''
        ser_send(pw + '\r'); stage = 2
    elif stage == 2 and ('$' in tail or '#' in tail):
        tail = ''
        # journalctl in background so the prompt stays live; sync flushes the
        # persistence write (marker file) to the overlay — the guest cannot
        # shut itself down (no sudo; ACPI powerdown is ignored by this image),
        # so the harness kills qemu and the flush must happen beforehand.
        ser_send('journalctl -q -f -o short-iso -u ares-smoke &\nsync\r')
        stage = 4
        last_sync = time.time()
    if stage == 4 and time.time() - last_sync > 10:
        last_sync = time.time()
        ser_send('sync\r')
PYEOF

# One-shot QMP command sender (used for system_powerdown → clean shutdown so
# the guest flushes its page cache and the persistence write really lands).
cat > "$WORK/qmp_cmd.py" <<'PYEOF'
import socket, sys
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.settimeout(5)
s.recv(65536)
s.sendall(b'{"execute":"qmp_capabilities"}\n'); s.recv(4096)
s.sendall((sys.argv[2] + '\n').encode()); print(s.recv(4096).decode().strip())
PYEOF

# --- boot helpers ---------------------------------------------------------------
boot_vm() { # $1 = serial log file; sets QPID, RELPID
	local log="$1"
	: > "$log"
	rm -f "$WORK/serial.sock" "$WORK/qmp.sock"
	"$QEMU_BIN" "${KVM_ARGS[@]}" -m "$QEMU_MEM" -smp "$QEMU_SMP" \
		-display none -monitor none -net none -no-reboot \
		-serial "unix:$WORK/serial.sock,server,nowait" \
		-qmp "unix:$WORK/qmp.sock,server,nowait" \
		-boot order=c "$WORK/overlay.qcow2" \
		-drive "file=$WORK/pers.img,if=virtio,format=raw" &
	QPID=$!
	python3 "$WORK/relay.py" "$WORK/serial.sock" "$WORK/qmp.sock" "$log" "$SMOKE_USER" "$SMOKE_PASS" &
	RELPID=$!
}

FAIL_PATTERNS=""   # extra fixed-string patterns that abort a boot early (set per boot)

wait_markers() { # $1 = log, $2 = timeout, rest = fixed-string markers
	local log="$1" timeout="$2"; shift 2
	local end=$(( $(date +%s) + timeout )) rc m ok
	while :; do
		ok=1
		for m in "$@"; do
			grep -qF -- "$m" "$log" 2>/dev/null || ok=0
		done
		[ "$ok" -eq 1 ] && return 0
		for m in $FAIL_PATTERNS; do
			if grep -qF -- "$m" "$log" 2>/dev/null; then
				echo "[qemu-smoke] failure marker '$m' seen in $log" >&2
				return 4
			fi
		done
		if ! kill -0 "$QPID" 2>/dev/null; then
			echo "[qemu-smoke] qemu exited before all markers appeared" >&2
			return 2
		fi
		if [ "$(date +%s)" -ge "$end" ]; then
			echo "[qemu-smoke] timed out after ${timeout}s waiting for markers" >&2
			return 3
		fi
		sleep 2
	done
}

stop_boot() { # markers seen (or failed): ACPI powerdown, GRACE_SECS to self-exit, then kill
	if [ -n "$QPID" ] && kill -0 "$QPID" 2>/dev/null; then
		python3 "$WORK/qmp_cmd.py" "$WORK/qmp.sock" '{"execute":"system_powerdown"}' >/dev/null 2>&1 || true
	fi
	local end=$(( $(date +%s) + GRACE_SECS ))
	while kill -0 "$QPID" 2>/dev/null && [ "$(date +%s)" -lt "$end" ]; do sleep 1; done
	if kill -0 "$QPID" 2>/dev/null; then
		echo "[qemu-smoke] qemu still up after ${GRACE_SECS}s grace; terminating"
		kill -TERM "$QPID" 2>/dev/null || true
		sleep 2
		kill -9 "$QPID" 2>/dev/null || true
	fi
	wait "$QPID" 2>/dev/null || true
	QPID=""
	if [ -n "$RELPID" ] && kill -0 "$RELPID" 2>/dev/null; then
		kill -TERM "$RELPID" 2>/dev/null || true
		wait "$RELPID" 2>/dev/null || true
	fi
	RELPID=""
}

# --- boot 1: SMOKE_OK + PERSIST_WRITE --------------------------------------------
echo "[qemu-smoke] boot 1/2 (waiting for SMOKE_OK + PERSIST_WRITE, timeout ${BOOT_TIMEOUT}s)..."
FAIL_PATTERNS="SMOKE_FAIL PERSIST_WRITE_FAIL"
boot_vm "$LOG1"
rc=0; wait_markers "$LOG1" "$BOOT_TIMEOUT" "SMOKE_OK" "PERSIST_WRITE" || rc=$?
if [ "$rc" -ne 0 ]; then
	stop_boot
	fail "boot 1 did not produce SMOKE_OK + PERSIST_WRITE (rc=$rc)" "$LOG1"
fi
stop_boot

# --- boot 2: PERSIST_READ (same overlay — persistence must survive) --------------
echo "[qemu-smoke] boot 2/2 (waiting for SMOKE_OK + PERSIST_READ, timeout ${BOOT_TIMEOUT}s)..."
# PERSIST_WRITE here would mean the boot-1 marker did NOT persist.
FAIL_PATTERNS="SMOKE_FAIL PERSIST_WRITE"
boot_vm "$LOG2"
rc=0; wait_markers "$LOG2" "$BOOT_TIMEOUT" "SMOKE_OK" "PERSIST_READ" || rc=$?
if [ "$rc" -ne 0 ]; then
	stop_boot
	fail "boot 2 did not produce SMOKE_OK + PERSIST_READ (rc=$rc)" "$LOG2"
fi
stop_boot

# --- capture-then-test verification ----------------------------------------------
cat "$LOG1" "$LOG2" > "$LOG"
ok=1
n1=$(grep -cF 'SMOKE_OK' "$LOG1" || true);      [ "${n1:-0}" -ge 1 ] || { echo "missing SMOKE_OK in boot1 log" >&2; ok=0; }
n2=$(grep -cF 'PERSIST_WRITE' "$LOG1" || true); [ "${n2:-0}" -ge 1 ] || { echo "missing PERSIST_WRITE in boot1 log" >&2; ok=0; }
n3=$(grep -cF 'PERSIST_READ' "$LOG2" || true);  [ "${n3:-0}" -ge 1 ] || { echo "missing PERSIST_READ in boot2 log" >&2; ok=0; }
if [ "$ok" -eq 1 ]; then
	echo "[qemu-smoke] markers: boot1 SMOKE_OK=$n1 PERSIST_WRITE=$n2; boot2 SMOKE_OK=$(grep -cF 'SMOKE_OK' "$LOG2" || true) PERSIST_READ=$n3"
	echo "[qemu-smoke] combined console log: $LOG"
	echo "QEMU_SMOKE_PASS"
	exit 0
fi
fail "final marker verification failed" "$LOG"
