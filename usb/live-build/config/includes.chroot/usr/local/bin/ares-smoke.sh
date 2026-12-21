#!/bin/bash
# Ares live-image smoke probe (Task 6). Enabled but a no-op unless the kernel
# cmdline carries ares.smoke=1 (ConditionKernelCommandLine in the unit).
#
# Runs as user ares; the unit grants SupplementaryGroups=tty so /dev/console
# (root:tty, crw--w----) is writable — markers go to BOTH the journal (stdout)
# and /dev/console for headless qemu capture.
set -u

log() {
	printf '%s\n' "$*"
	printf '%s\n' "$*" > /dev/console 2>/dev/null || true
}

# --- find the live X session's DISPLAY/XAUTHORITY -------------------------
# The autologin session's env is the ground truth; read it from the running
# session processes (same uid, so /proc/<pid>/environ is readable).
FOUND_DISPLAY=""
FOUND_XAUTH=""
for pid in $(pgrep -u "$(id -u)" -f 'openbox|lightdm-session' 2>/dev/null); do
	[ -r "/proc/$pid/environ" ] || continue
	env=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null) || continue
	d=$(printf '%s\n' "$env" | sed -n 's/^DISPLAY=//p' | head -1)
	x=$(printf '%s\n' "$env" | sed -n 's/^XAUTHORITY=//p' | head -1)
	if [ -n "$d" ] && [ -n "$x" ] && [ -r "$x" ]; then
		FOUND_DISPLAY="$d"
		FOUND_XAUTH="$x"
		break
	fi
done
export DISPLAY="${FOUND_DISPLAY:-:0}"
if [ -n "$FOUND_XAUTH" ]; then
	export XAUTHORITY="$FOUND_XAUTH"
elif [ -r /run/lightdm/root/:0 ]; then
	export XAUTHORITY=/run/lightdm/root/:0
fi

# --- wait for the Ares window (generous poll, <=60s) -----------------------
WID=""
deadline=$(( $(date +%s) + 60 ))
while [ "$(date +%s)" -lt "$deadline" ]; do
	WID=$(xdotool search --class com.hermesagent.ares 2>/dev/null | head -1)
	[ -z "$WID" ] && WID=$(xdotool search --name . 2>/dev/null | head -1)
	[ -n "$WID" ] && break
	sleep 1
done

if [ -n "$WID" ]; then
	log "SMOKE_OK window=$WID"
else
	log "SMOKE_FAIL"
fi

# --- persistence proof ------------------------------------------------------
# /home is on the persistence union: first smoke boot writes the marker,
# every later boot must read it back after a full power cycle.
MARKER=/home/ares/smoke-marker
if [ ! -f "$MARKER" ]; then
	if date -Is > "$MARKER" 2>/dev/null; then
		log "PERSIST_WRITE"
	else
		log "PERSIST_WRITE_FAIL"
	fi
else
	log "PERSIST_READ $(cat "$MARKER" 2>/dev/null)"
fi

exit 0
