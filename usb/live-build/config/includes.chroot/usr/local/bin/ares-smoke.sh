#!/bin/bash
# Ares live-image smoke probe (Task 6). Enabled but a no-op unless the kernel
# cmdline carries ares.smoke=1 (ConditionKernelCommandLine in the unit).
#
# Runs as ROOT (the unit dropped User=ares: /dev/console is 0600 root-owned on
# real boots, so markers only land there from a root context). Markers go to
# BOTH the journal (stdout) and /dev/console for headless qemu capture. The
# xdotool probe runs as ares via runuser with the discovered session env —
# root can read any /proc/<pid>/environ, so discovery is easier than before.
set -u

log() {
	printf '%s\n' "$*"
	printf '%s\n' "$*" > /dev/console 2>/dev/null || true
}

# --- X session discovery (re-run every poll iteration) ----------------------
# The unit fires when lightdm.service is active, which can PRECEDE the
# autologin session spawning openbox — so discovery must be retried inside the
# poll loop, not run once at script start. The autologin session's env is the
# ground truth; read it from the running session processes (root reads any
# uid's /proc/<pid>/environ).
FOUND_DISPLAY=""
FOUND_XAUTH=""
discover_x_session() {
	[ -n "$FOUND_XAUTH" ] && return 0  # already have a usable pair
	local pid env d x
	for pid in $(pgrep -u ares -f 'openbox|lightdm-session' 2>/dev/null); do
		[ -r "/proc/$pid/environ" ] || continue
		env=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null) || continue
		d=$(printf '%s\n' "$env" | sed -n 's/^DISPLAY=//p' | head -1)
		x=$(printf '%s\n' "$env" | sed -n 's/^XAUTHORITY=//p' | head -1)
		if [ -n "$d" ] && [ -n "$x" ] && [ -r "$x" ]; then
			FOUND_DISPLAY="$d"
			FOUND_XAUTH="$x"
			return 0
		fi
	done
	# Fallback: lightdm's greeter xauth is root-only; copy it to an
	# ares-readable spot so the runuser probe can use it too.
	if [ -z "$FOUND_XAUTH" ] && [ -r /run/lightdm/root/:0 ]; then
		install -m 0600 -o ares -g ares /run/lightdm/root/:0 /run/ares-smoke-xauth 2>/dev/null || return 1
		FOUND_DISPLAY=":0"
		FOUND_XAUTH=/run/ares-smoke-xauth
		return 0
	fi
	return 1
}

# xdotool always runs as ares with the discovered session env (the X socket
# and cookie belong to the ares session; running as ares keeps auth honest).
xdo() {
	[ -n "$FOUND_DISPLAY" ] && [ -n "$FOUND_XAUTH" ] || return 1
	runuser -u ares -- env DISPLAY="$FOUND_DISPLAY" XAUTHORITY="$FOUND_XAUTH" xdotool "$@"
}

# --- Ares window identification ----------------------------------------------
# The probe must NOT print SMOKE_OK unless an Ares window is actually found:
# class com.hermesagent.ares, or a title containing "Ares". A bare
# `xdotool search --name .` would match trayer/nm-applet windows and
# false-pass if Ares crashed at startup.
is_ares_window() {
	local w="$1" cls name
	[ -n "$w" ] || return 1
	cls=$(xdo getwindowclassname "$w" 2>/dev/null)
	[ "$cls" = "com.hermesagent.ares" ] && return 0
	name=$(xdo getwindowname "$w" 2>/dev/null)
	case "$name" in
		*Ares*) return 0 ;;
	esac
	return 1
}

find_ares_window() {
	local wid
	wid=$(xdo search --class com.hermesagent.ares 2>/dev/null | head -1)
	if [ -n "$wid" ] && is_ares_window "$wid"; then
		printf '%s' "$wid"
		return 0
	fi
	# Title fallback (same pattern as the Openbox autostart fullscreen loop),
	# verified per-candidate so a non-Ares window can never satisfy the gate.
	for wid in $(xdo search --name Ares 2>/dev/null); do
		if is_ares_window "$wid"; then
			printf '%s' "$wid"
			return 0
		fi
	done
	return 1
}

# --- wait for the Ares window (generous poll, <=60s) ------------------------
WID=""
deadline=$(( $(date +%s) + 60 ))
while [ "$(date +%s)" -lt "$deadline" ]; do
	discover_x_session || true   # re-discovers until the session exists
	WID=$(find_ares_window)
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
	# Written as ares so the marker lands on the persistence union owned by
	# the session user (Task 7 reflash-preservation reads it back as root).
	if runuser -u ares -- bash -c 'date -Is > "$1"' _ "$MARKER" 2>/dev/null; then
		log "PERSIST_WRITE"
	else
		log "PERSIST_WRITE_FAIL"
	fi
else
	log "PERSIST_READ $(cat "$MARKER" 2>/dev/null)"
fi

exit 0
