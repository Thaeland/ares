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
# Marker capture: markers are written by ares-smoke.service (runs as ROOT)
# directly to /dev/console, so they land on the serial stream unmodified —
# the PASS criteria are satisfied by the serial console log alone. The serial
# is a socket relayed to the log file (bidirectional) for two reasons:
#   1. The image's syslinux menu has no timeout, so the guest waits at
#      "Press ENTER to boot" forever. We attach a QMP socket and press Enter.
#   2. The guest has no in-guest poweroff path for the harness (no sudo; ACPI
#      powerdown is ignored), so we log into the serial getty and inject
#      periodic `sync` to flush the persistence write to the disk before the
#      harness kills qemu after the grace period. The relay also echoes the
#      /proc/mounts persistence-union evidence into the log, and stamps the
#      wall-clock time it saw PERSIST_WRITE so boot 2's PERSIST_READ timestamp
#      can be cross-checked against boot 1.
#
# Persistence: the image's own persistence partition carries /persistence.conf
# at its root (fixed in c1041492), so live-boot mounts /home as an overlay with
# upperdir on that partition — no shim disk is attached. The harness asserts
# the union is actually active (upperdir=/run/live/persistence/... in the
# boot 1 log) instead of silently falling back to the tmpfs upper.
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
	IMG="$(ls "$DIST"/ares-live-*-smoke.img 2>/dev/null | sort -V | tail -1 || true)"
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

# No shim disk: the image's own persistence partition (label "persistence",
# /persistence.conf at its root) must activate the /home union by itself.
# The relay echoes /proc/mounts evidence into the log and the final
# verification below asserts it.

# --- serial relay: log file + QMP Enter + console login + sync flush -----------
cat > "$WORK/relay.py" <<'PYEOF'
import datetime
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
stage = 0          # 0 login, 1 password, 2 shell, 4 sync loop
stamped = False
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
        # Shell acquired. HARNESS_SHELL_OK proves the getty login actually
        # succeeded (bash side asserts it; absence names login failure).
        # Echo the persistence-union evidence into the log PREFIXED with
        # PERSIST_EVIDENCE: the terminal echo of this typed command also lands
        # in the log, but it can never contain "PERSIST_EVIDENCE upperdir=..."
        # (in the echo the sentinel is followed by the sed expression), so the
        # bash-side gate can only match real grep output. sync keeps flushing
        # the marker: the guest cannot shut itself down (no sudo; ACPI powerdown
        # ignored), so the harness kills qemu and the flush must happen first.
        ser_send('echo HARNESS_SHELL_OK\r')
        ser_send("grep -o 'upperdir=/run/live/persistence[^,]*' /proc/mounts"
                 " | sed 's/^/PERSIST_EVIDENCE /' || echo NO_PERSISTENCE_MOUNT; sync\r")
        stage = 4
        last_sync = time.time()
    if stage == 4 and time.time() - last_sync > 10:
        last_sync = time.time()
        ser_send('sync\r')
    # Wall-clock stamp when the boot-1 marker hit the console, so boot 2's
    # PERSIST_READ timestamp can be cross-checked against it. Lowercase label
    # so this line can never trip the PERSIST_WRITE fail-pattern.
    if not stamped and 'PERSIST_WRITE' in tail:
        stamped = True
        ts = datetime.datetime.now(datetime.timezone.utc).isoformat().encode()
        log.write(b'\r\nHARNESS: persist-write seen at ' + ts + b'\r\n')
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
		-boot order=c "$WORK/overlay.qcow2" &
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
# persist_gate <log> — prove the persistence unions are REAL grep output from
# inside the guest, not the terminal echo of the typed command. The relay
# prefixes each real line with "PERSIST_EVIDENCE "; the echoed command line
# contains the sentinel only inside the sed expression ("PERSIST_EVIDENCE /"),
# never "PERSIST_EVIDENCE upperdir=...", so echo-only content cannot pass.
# All three unions from the image's /persistence.conf are asserted per boot.
persist_gate() {
	local log="$1" u rc=0
	for u in home etc/NetworkManager var/lib/tailscale; do
		grep -qE "PERSIST_EVIDENCE upperdir=/run/live/persistence/[^,]*/${u}/rw" "$log" \
			|| { echo "$(basename "$log"): persistence union '$u' NOT proven (no sentinel-prefixed upperdir evidence — persistence fell back to tmpfs, or the getty login never ran the evidence command)" >&2; rc=1; }
	done
	return $rc
}

cat "$LOG1" "$LOG2" > "$LOG"
ok=1
n1=$(grep -cF 'SMOKE_OK' "$LOG1" || true);      [ "${n1:-0}" -ge 1 ] || { echo "missing SMOKE_OK in boot1 log" >&2; ok=0; }
n2=$(grep -cF 'PERSIST_WRITE' "$LOG1" || true); [ "${n2:-0}" -ge 1 ] || { echo "missing PERSIST_WRITE in boot1 log" >&2; ok=0; }
n3=$(grep -cF 'PERSIST_READ' "$LOG2" || true);  [ "${n3:-0}" -ge 1 ] || { echo "missing PERSIST_READ in boot2 log" >&2; ok=0; }
# The getty login must have succeeded in BOTH boots (relay injects this
# sentinel right after shell acquisition; absence = login failure).
for lg in "$LOG1" "$LOG2"; do
	grep -qF 'HARNESS_SHELL_OK' "$lg" \
		|| { echo "$(basename "$lg"): HARNESS_SHELL_OK missing — getty login failed (check SMOKE_USER/SMOKE_PASS)" >&2; ok=0; }
done
# Persistence unions proven on the image's own partition, in BOTH boots.
persist_gate "$LOG1" || ok=0
persist_gate "$LOG2" || ok=0
# boot2's PERSIST_READ timestamp must match boot1's wall-clock write stamp
# (±5 min): proves the marker survived the power cycle, not a fresh re-write.
# (GNU date/coreutils -d parsing of ISO-8601 is required; host is Linux.)
ts1=$(grep -oE 'persist-write seen at [0-9T:.+-]+' "$LOG1" | head -1 | awk '{print $4}')
ts2=$(grep -m1 -oE 'PERSIST_READ [0-9T:.+-]+' "$LOG2" | awk '{print $2}')
d1=$(date -d "$ts1" +%s 2>/dev/null || true); d2=$(date -d "$ts2" +%s 2>/dev/null || true)
if [ -n "$d1" ] && [ -n "$d2" ]; then
	d=$(( d2 - d1 )); [ "${d#-}" -le 300 ] \
		|| { echo "PERSIST_READ timestamp $ts2 does not match boot1 write stamp $ts1 (delta ${d}s)" >&2; ok=0; }
else
	echo "could not extract PERSIST_READ/write timestamps (ts1='$ts1' ts2='$ts2')" >&2; ok=0
fi
if [ "$ok" -eq 1 ]; then
	echo "[qemu-smoke] markers: boot1 SMOKE_OK=$n1 PERSIST_WRITE=$n2; boot2 SMOKE_OK=$(grep -cF 'SMOKE_OK' "$LOG2" || true) PERSIST_READ=$n3"
	echo "[qemu-smoke] combined console log: $LOG"
	echo "QEMU_SMOKE_PASS"
	exit 0
fi
fail "final marker verification failed" "$LOG"
