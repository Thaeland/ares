#!/usr/bin/env bash
# usb/verify_image.sh — verify built live-image artifacts (Task 5 verification
# harness; reusable by Tasks 6/7). Runs its checks inside a privileged
# debian:12 container (loop devices + fs tools), against dist/ artifacts.
#
# Usage: usb/verify_image.sh [normal|smoke]   (default: normal)
#
# Checks (all output captured to variables and tested — never `cmd | grep || echo OK`):
#   - img/iso exist non-empty
#   - fdisk -l: MBR/dos label + partition 2 present
#   - persistence partition: ext4, LABEL=persistence, loop-mounted READ-ONLY
#     (rw mounts would dirty the image and break SHA256SUMS-live), and
#     /persistence.conf AT THE PARTITION ROOT (where live-boot actually reads
#     it) equals the union lines from usb/live-build/config/persistence.conf
#   - syslinux cfg in the img: boot=live + persistence; smoke flavor must
#     carry ares.smoke=1 AND console=ttyS0,115200; normal must carry neither
#   - squashfs in the img: /opt/ares/ares, /home/ares, ares user in passwd,
#     ares-smoke.service unit, no bundle content leaked from /inject
#   - ISO: El Torito boot info, isolinux live.cfg + grub.cfg bootargs per
#     flavor, /EFI/BOOT entry present (hybrid UEFI payload)
#
# Exit 0 iff all checks pass.
set -u

if [ "${ARES_VERIFY_INSIDE:-0}" = 1 ]; then
	# ---------- inside the container ----------
	FLAVOR="${1:-normal}"
	SUFFIX=""; [ "$FLAVOR" = smoke ] && SUFFIX="-smoke"
	VERSION="$(sed -nE 's/^version:[[:space:]]*([^+[:space:]]+)\+.*/\1/p' /work/pubspec.yaml)"
	IMG="/work/dist/ares-live-${VERSION}${SUFFIX}.img"
	ISO="/work/dist/ares-live-${VERSION}${SUFFIX}.iso"
	# No udev in the container: pre-create loop nodes for losetup.
	for i in 0 1 2 3 4 5 6 7; do [ -e "/dev/loop${i}" ] || mknod "/dev/loop${i}" b 7 "$i"; done
	PASS=0; FAIL=0
	ok()  { echo "PASS: $1"; PASS=$((PASS+1)); }
	bad() { echo "FAIL: $1"; FAIL=$((FAIL+1)); }
	apt-get update -qq >/dev/null 2>&1
	apt-get -qq -y install fdisk e2fsprogs squashfs-tools genisoimage file >/dev/null 2>&1

	echo "=== flavor=$FLAVOR img=$IMG iso=$ISO ==="
	[ -s "$IMG" ] && ok "img exists non-empty ($(stat -c%s "$IMG") bytes)" || bad "img missing/empty"
	[ -s "$ISO" ] && ok "iso exists non-empty ($(stat -c%s "$ISO") bytes)" || bad "iso missing/empty"
	echo "--- file(1) on img:"; file "$IMG"

	echo "--- fdisk -l on img:"
	FD="$(fdisk -l "$IMG" 2>&1)"; echo "$FD"
	echo "$FD" | grep -q "Disklabel type: dos" && ok "img is MBR/dos (BIOS boot)" || bad "img not dos label"
	P2LINE="$(sfdisk -d "$IMG" | grep '^.*img2 :')"
	[ -n "$P2LINE" ] && ok "partition 2 present: $P2LINE" || bad "partition 2 missing"

	# persistence partition (loop by byte offset; no udev in container)
	PSTART="$(printf '%s' "$P2LINE" | sed -E 's/.*start= *([0-9]+).*/\1/')"
	PSIZE="$(printf '%s' "$P2LINE" | sed -E 's/.*size= *([0-9]+).*/\1/')"
	LOOP2="$(losetup -f --show -o $((PSTART*512)) --sizelimit $((PSIZE*512)) "$IMG")"
	BLKID_OUT="$(blkid "$LOOP2")"; echo "blkid: $BLKID_OUT"
	echo "$BLKID_OUT" | grep -q 'LABEL="persistence"' && ok "persistence partition label" || bad "persistence label missing"
	echo "$BLKID_OUT" | grep -q 'ext4' && ok "persistence partition is ext4" || bad "persistence not ext4"
	mkdir -p /mnt/p && mount -o ro "$LOOP2" /mnt/p
	PCONF="$(cat /mnt/p/persistence.conf 2>&1)"
	EXPECTED="$(grep -vE '^[[:space:]]*(#|$)' /work/usb/live-build/config/persistence.conf)"
	[ "$PCONF" = "$EXPECTED" ] && ok "root /persistence.conf matches reviewed union lines" || bad "persistence.conf mismatch: got [$PCONF] want [$EXPECTED]"
	[ -e /mnt/p/conf/persistence.conf ] && bad "stale /conf/persistence.conf present (live-boot reads the ROOT one)" || ok "no stale /conf/persistence.conf"
	echo "persistence.conf content:"; echo "$PCONF"
	umount /mnt/p; losetup -d "$LOOP2"

	# rootfs partition 1: boot args + app presence
	P1LINE="$(sfdisk -d "$IMG" | grep '^.*img1 :')"
	P1START="$(printf '%s' "$P1LINE" | sed -E 's/.*start= *([0-9]+).*/\1/')"
	P1SIZE="$(printf '%s' "$P1LINE" | sed -E 's/.*size= *([0-9]+).*/\1/')"
	LOOP1="$(losetup -f --show -o $((P1START*512)) --sizelimit $((P1SIZE*512)) "$IMG")"
	mkdir -p /mnt/r && mount -o ro "$LOOP1" /mnt/r
	echo "--- syslinux cfg APPEND line(s):"
	SYSL="$(cat /mnt/r/syslinux/*.cfg 2>&1)"
	APPLINE="$(printf '%s\n' "$SYSL" | grep -E '^[[:space:]]*append[[:space:]]')"
	printf '%s\n' "$APPLINE"
	echo "$APPLINE" | grep -q 'boot=live' && ok "syslinux carries boot=live" || bad "syslinux missing boot=live"
	if [ "$FLAVOR" = smoke ]; then
		echo "$APPLINE" | grep -q 'ares.smoke=1' && ok "smoke syslinux carries ares.smoke=1" || bad "smoke syslinux missing ares.smoke=1"
		echo "$APPLINE" | grep -q 'console=ttyS0,115200' && ok "smoke syslinux carries console=ttyS0,115200" || bad "smoke syslinux missing console arg"
	else
		echo "$APPLINE" | grep -q 'console=' && bad "normal syslinux unexpectedly has console=" || ok "normal syslinux has no console= arg"
		echo "$APPLINE" | grep -q 'ares.smoke' && bad "normal syslinux unexpectedly has ares.smoke" || ok "normal syslinux has no ares.smoke"
	fi
	echo "$APPLINE" | grep -q 'persistence' && ok "syslinux carries persistence param" || bad "syslinux missing persistence param"

	SQ=/mnt/r/live/filesystem.squashfs
	[ -f "$SQ" ] && ok "live/filesystem.squashfs present in img" || bad "squashfs missing"
	SBL="$(unsquashfs -l "$SQ" 2>/dev/null)"
	NAPP="$(printf '%s\n' "$SBL" | grep -c '^squashfs-root/opt/ares/ares$')"
	[ "$NAPP" = 1 ] && ok "/opt/ares/ares inside image squashfs" || bad "/opt/ares/ares NOT in squashfs"
	NHOM="$(printf '%s\n' "$SBL" | grep -c '^squashfs-root/home/ares')"
	[ "$NHOM" -ge 1 ] && ok "/home/ares inside image squashfs" || bad "/home/ares missing"
	rm -rf /tmp/sq && unsquashfs -q -f -d /tmp/sq "$SQ" etc/passwd 2>/dev/null
	PW="$(cat /tmp/sq/etc/passwd 2>&1)"
	echo "$PW" | grep -q '^ares:' && ok "ares user in image passwd" || bad "ares user missing"
	printf '%s\n' "$SBL" | grep -q 'ares-smoke.service' && ok "ares-smoke.service unit in squashfs" || bad "ares-smoke.service missing"
	NINJ="$(printf '%s\n' "$SBL" | grep -E '^squashfs-root/inject/bundle/' | wc -l)"
	[ "$NINJ" = 0 ] && ok "no bundle content leaked into squashfs" || bad "bundle leaked into squashfs ($NINJ files)"
	NDR="$(printf '%s\n' "$SBL" | grep -cE '^squashfs-root/inject(/bundle)?$')"
	[ "$NDR" = 0 ] && ok "no /inject dirs in squashfs" || echo "NOTE: $NDR empty /inject dir(s) in squashfs (cosmetic)"
	umount /mnt/r; losetup -d "$LOOP1"

	# ISO checks
	echo "--- isoinfo -d:"
	ISOINFO="$(isoinfo -d -i "$ISO" 2>&1)"; echo "$ISOINFO" | head -20
	echo "$ISOINFO" | grep -qi 'boot' && ok "iso has boot info" || bad "iso no boot info"
	ISOCFG="$( { isoinfo -J -i "$ISO" -x /isolinux/live.cfg 2>/dev/null || isoinfo -i "$ISO" -x '/ISOLINUX/LIVE.CFG;1' 2>/dev/null; } | tr -d '\0')"
	echo "--- ISO isolinux live.cfg APPEND:"
	IAPPLINE="$(printf '%s\n' "$ISOCFG" | grep -iE '^[[:space:]]*(append|APPEND)[[:space:]]')"; echo "$IAPPLINE"
	[ -n "$IAPPLINE" ] && ok "extracted ISO isolinux live.cfg APPEND" || bad "could not extract ISO live.cfg"
	if [ "$FLAVOR" = smoke ]; then
		echo "$IAPPLINE" | grep -q 'ares.smoke=1' && ok "ISO isolinux carries ares.smoke=1" || bad "ISO isolinux missing ares.smoke=1"
		echo "$IAPPLINE" | grep -q 'console=ttyS0,115200' && ok "ISO isolinux carries console=ttyS0,115200" || bad "ISO isolinux missing console arg"
	else
		echo "$IAPPLINE" | grep -q 'console=' && bad "normal ISO unexpectedly has console=" || ok "normal ISO has no console= arg"
	fi
	ISOGRUB="$(isoinfo -J -i "$ISO" -x /boot/grub/grub.cfg 2>/dev/null | tr -d '\0')"
	echo "--- ISO grub.cfg live line:"
	printf '%s\n' "$ISOGRUB" | grep -E 'linux|live-boot' | head -4
	if [ "$FLAVOR" = smoke ]; then
		echo "$ISOGRUB" | grep -q 'ares.smoke=1' && ok "ISO grub.cfg carries ares.smoke=1" || bad "ISO grub.cfg missing ares.smoke=1"
		echo "$ISOGRUB" | grep -q 'console=ttyS0,115200' && ok "ISO grub.cfg carries console=ttyS0,115200" || bad "ISO grub.cfg missing console arg"
	else
		echo "$ISOGRUB" | grep -q 'ares.smoke' && bad "normal ISO grub.cfg unexpectedly has ares.smoke" || ok "normal ISO grub.cfg has no ares.smoke"
		echo "$ISOGRUB" | grep -q 'console=' && bad "normal ISO grub.cfg unexpectedly has console=" || ok "normal ISO grub.cfg has no console= arg"
	fi
	isoinfo -f -i "$ISO" 2>/dev/null | grep -q '^/EFI/BOOT' && ok "ISO carries /EFI/BOOT (UEFI payload present)" || bad "ISO has no /EFI/BOOT entry"

	echo "=== RESULT flavor=$FLAVOR: PASS=$PASS FAIL=$FAIL ==="
	[ "$FAIL" = 0 ]
	exit
fi

# ---------- host side ----------
FLAVOR="${1:-normal}"
case "$FLAVOR" in normal|smoke) ;; *) echo "usage: usb/verify_image.sh [normal|smoke]" >&2; exit 1 ;; esac
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
docker run --rm --privileged -v "$REPO:/work" -e ARES_VERIFY_INSIDE=1 debian:12 \
	bash /work/usb/verify_image.sh "$FLAVOR"
