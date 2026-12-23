#!/bin/bash
# Bring Tailscale up from a `tailscale.key` file dropped on the USB stick's
# writable FAT (ESP) partition. Runs as root oneshot; guarded by the
# /var/lib/ares-live/tailscale-done stamp (unit ConditionPathExists too).
#
# Failure policy (binding): NEVER fail the boot. Always exit 0; stamp ONLY on
# success so a failed attempt retries on the next boot.
set -u

STAMP=/var/lib/ares-live/tailscale-done
MNT=/mnt/ares-esp

log() { printf 'ares-tailscale-key: %s\n' "$*"; }

[ -f "$STAMP" ] && exit 0

mkdir -p "$MNT"
KEYFILE=""
# Newline-separated device list: iterate LINE BY LINE. (`for d in "$DEVS"`
# would treat the whole multi-line string as one word and break with 2+ FAT
# partitions — e.g. ESP + a data FAT.)
DEVS=$(lsblk -rn -o NAME,FSTYPE,TYPE 2>/dev/null | awk '$3=="part" && ($2=="vfat" || $2=="msdos" || $2=="fat32" || $2=="fat16") {print "/dev/" $1}')
while IFS= read -r d; do
	[ -n "$d" ] || continue
	mount -o ro "$d" "$MNT" 2>/dev/null || continue
	if [ -f "$MNT/tailscale.key" ]; then
		KEYFILE="$MNT/tailscale.key"
		break
	fi
	umount "$MNT" 2>/dev/null || true
done <<< "$DEVS"

if [ -z "$KEYFILE" ]; then
	log "no tailscale.key on any FAT partition; nothing to do"
	exit 0
fi

# Single-line key; tolerate CRLF from a Windows-edited file.
KEY="$(head -1 "$KEYFILE" | tr -d '\r\n')"
if [ -z "$KEY" ]; then
	log "tailscale.key is empty; leaving unstamped for retry next boot"
	umount "$MNT" 2>/dev/null || true
	exit 0
fi

if tailscale up --authkey="$KEY" --hostname ares-live; then
	mkdir -p /var/lib/ares-live
	date -Is > "$STAMP"
	log "tailscale up succeeded; stamped $STAMP"
else
	log "tailscale up FAILED; leaving unstamped for retry next boot"
fi

umount "$MNT" 2>/dev/null || true
exit 0
