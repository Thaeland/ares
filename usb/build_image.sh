#!/usr/bin/env bash
# usb/build_image.sh — build the Portable Ares live image (RAW .img + hybrid
# .iso + SHA256SUMS) by running Debian live-build inside a privileged Debian 12
# Docker container. The Ares app is never compiled here: the prebuilt bundle
# (dist/bundle/, from docker/build_bundle.sh, or --bundle <dir>) is bind-mounted
# at /inject/bundle and installed by usb/live-build/config/hooks/normal/00-inject-bundle.chroot.
#
# Usage:
#   usb/build_image.sh [--smoke] [--bundle <dir>]
#
#   --smoke          build the smoke flavor: appends `ares.smoke=1
#                    console=ttyS0,115200` to the live-boot kernel cmdline
#                    (passed as a later --bootappend-live duplicate to
#                    usb/live-build/auto/config, which forwards "$@" to
#                    `lb config noauto` so later duplicates win). Artifacts
#                    gain a `-smoke` suffix so Task 6 can tell flavors apart.
#   --bundle <dir>   Ares linux bundle dir (default: dist/bundle).
#
# Environment:
#   PERSIST_SIZE_GB  size to grow the RAW image by for the persistence
#                    partition (default: 2).
#   LB_KEEP=1        keep an existing build dir (resume; stages skip via
#                    live-build stage files). Default wipes for reproducibility.
#
# Outputs (dist/ is gitignored):
#   dist/ares-live-<version>[-smoke].img   RAW, dd-able, + persistence partition
#   dist/ares-live-<version>[-smoke].iso   hybrid ISO (Ventoy-friendly)
#   dist/SHA256SUMS-live                   regenerated to cover all ares-live-* artifacts
#
# Notes on the live-build 20230502 interface (verified against the package in
# the build container):
#   - `--binary-image` takes a SINGLE value (binary_hdd does an exact
#     `!= "hdd"` test); comma combos like `iso,hdd` are NOT supported. So each
#     flavor runs the binary stage twice: once configured for `hdd` (the
#     auto/config default) and once re-configured for `iso-hybrid` after
#     deleting only the image-type-dependent binary stage files (never
#     `lb binary --force` — it re-runs binary_chroot and re-swaps the chroot
#     tree). The bootstrap/chroot stages are cached between the two passes
#     (stage files are plain existence markers; bootargs and image type only
#     affect the binary stage).
#   - The bundle must be visible INSIDE the chroot for the .chroot hook, but
#     must NOT be inside the squashfs. So the bind-mount is attached after
#     `lb bootstrap` and detached right after `lb chroot` — which is why the
#     stage sequence is explicit (config/bootstrap/chroot/binary) instead of a
#     single `lb build` (whose Auto_build_config would also re-run `lb config`
#     without our extra args on a fresh tree).
#   - The RAW hdd image is BIOS/MBR (syslinux): binary_grub-efi exits early for
#     image type hdd in this live-build version, so the .img carries no ESP.
#     The hybrid ISO carries grub-efi (UEFI) + syslinux (BIOS). See task report.
set -euo pipefail

usage() { sed -n '2,30p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

FLAVOR=normal
BUNDLE=""
while [ $# -gt 0 ]; do
	case "$1" in
		--smoke) FLAVOR=smoke; shift ;;
		--bundle) BUNDLE="${2:?--bundle needs a directory}"; shift 2 ;;
		-h|--help) usage; exit 0 ;;
		*) echo "build_image.sh: unknown argument: $1" >&2; usage >&2; exit 1 ;;
	esac
done

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Serialize builds. Two concurrent runs share dist/.lb-build/<flavor> and
# clobber each other's build dir, container script, and log — bash reads the
# in-container script incrementally, so a mid-run rewrite corrupts execution.
mkdir -p "$REPO/dist"
exec 9>"$REPO/dist/.build_image.lock"
if ! flock -n 9; then
	echo "build_image.sh: another build is in progress (dist/.build_image.lock held)" >&2
	exit 1
fi
cd "$REPO"

# Version exactly as .github/workflows/release.yml's linux job extracts it
# (sed strips the +build suffix: "version: 5.5.7+6069" -> "5.5.7").
VERSION="$(sed -nE 's/^version:[[:space:]]*([^+[:space:]]+)\+.*/\1/p' pubspec.yaml)"
if [ -z "$VERSION" ]; then
	echo "build_image.sh: could not read version from pubspec.yaml" >&2
	exit 1
fi

# Bundle resolution: default dist/bundle/, error if absent unless --bundle.
if [ -z "$BUNDLE" ]; then
	BUNDLE="$REPO/dist/bundle"
	if [ ! -d "$BUNDLE" ]; then
		echo "build_image.sh: $BUNDLE not found — run docker/build_bundle.sh first, or pass --bundle <dir>" >&2
		exit 1
	fi
fi
BUNDLE="$(cd "$BUNDLE" && pwd)"
if [ ! -f "$BUNDLE/ares" ]; then
	echo "build_image.sh: $BUNDLE/ares missing — is this a flutter linux bundle?" >&2
	exit 1
fi

PERSIST_SIZE_GB="${PERSIST_SIZE_GB:-2}"
SUFFIX=""
[ "$FLAVOR" = smoke ] && SUFFIX="-smoke"

if ! docker info >/dev/null 2>&1; then
	echo "build_image.sh: cannot reach the Docker daemon (run via 'newgrp docker -c ...' or add yourself to the docker group)" >&2
	exit 1
fi

BUILD_REL="dist/.lb-build/$FLAVOR"
BUILD_DIR="$REPO/$BUILD_REL"
if [ "${LB_KEEP:-0}" != 1 ]; then
	rm -rf "$BUILD_DIR" 2>/dev/null || true
	if [ -e "$BUILD_DIR" ]; then
		# Leftovers owned by root from a container run that died before its
		# chown-back step: remove them from inside a container.
		docker run --rm -v "$REPO:/work" debian:12 rm -rf "/work/$BUILD_REL"
	fi
fi
mkdir -p "$BUILD_DIR"
# Copy the reviewed live-build config tree out of usb/ so all build droppings
# (chroot/, binary/, live-image-*, .build/, cache/) land under gitignored dist/.
# The tree is standalone (fix round 2026-12-21): hooks live in
# config/hooks/normal/ (live-build 20230502 globs only hooks/{normal,live}/*.chroot),
# the tailscale repo authenticates via the trusted.gpg.d copy of its key
# (no signed-by), and auto/config carries archive-areas/debootstrap/firmware
# settings. No build-copy patches here.
cp -a usb/live-build/. "$BUILD_DIR/"

# Seed the apt/debootstrap cache from the sibling flavor build if present —
# the package set is identical between flavors, so the smoke build reuses it.
# The copy runs inside a throwaway container as root: the debootstrap cache
# contains device nodes (cache/bootstrap/root/dev/*) that an unprivileged
# host-side `cp -a` cannot create.
sibling_rel=".lb-build/$([ "$FLAVOR" = smoke ] && echo normal || echo smoke)/cache"
if [ -d "dist/${sibling_rel}" ] && [ ! -d "$BUILD_DIR/cache" ]; then
	docker run --rm -v "$REPO/dist:/d" debian:12 \
		sh -c "cp -a /d/${sibling_rel} /d/.lb-build/${FLAVOR}/cache"
fi

# The in-container build script (lives under gitignored dist/, next to the
# copied config tree).
cat > "$BUILD_DIR/.container-build.sh" <<'CONTAINER_EOF'
#!/bin/bash
set -eux
set -o pipefail
export DEBIAN_FRONTEND=noninteractive

apt-get update -qq
apt-get install -y -qq --no-install-recommends \
	live-build fdisk e2fsprogs dosfstools ca-certificates wget cpio >/dev/null

# No udev in the container: pre-create loop nodes (live-build's binary_hdd
# calls `losetup -f` and needs the nodes to exist; the kernel allocates the
# devices dynamically via /dev/loop-control).
for i in 0 1 2 3 4 5 6 7; do
	[ -e "/dev/loop${i}" ] || mknod "/dev/loop${i}" b 7 "$i"
done

cd "/work/${BUILD_REL}"

# Extra args for auto/config. Later duplicates override the ones baked into
# auto/config (auto/config ends with `lb config noauto ... "${@}"`). The tree
# itself carries all base settings now (fix round landed them in auto/config);
# only the flavor-specific bootargs are added here.
cfg_args=()
if [ "${FLAVOR}" = smoke ]; then
	cfg_args+=(--bootappend-live "boot=live components quiet persistence ares.autologin=1 ares.smoke=1 console=ttyS0,115200")
fi

IMG_OUT="/work/dist/ares-live-${VERSION}${SUFFIX}.img"
ISO_OUT="/work/dist/ares-live-${VERSION}${SUFFIX}.iso"

# --- config + bootstrap + chroot (shared by both image passes) --------------
lb config "${cfg_args[@]+"${cfg_args[@]}"}"

# Plain `lb bootstrap` now that the tree is standalone: the tailscale repo has
# no signed-by option, so the key live-build installs to
# /etc/apt/trusted.gpg.d/ (bootstrap_archives/binary_archives) authenticates
# it — no keyring seeding or stage expansion needed.
lb bootstrap

# The bundle must be visible inside the chroot for the .chroot inject hook, but
# must not end up inside the squashfs — attach after bootstrap, detach after chroot.
mkdir -p chroot/inject/bundle
mount --bind /inject/bundle chroot/inject/bundle
inject_cleanup() { umount -l chroot/inject/bundle 2>/dev/null || true; }
trap inject_cleanup EXIT
lb chroot
# live-build's chroot stage end already unmounts everything under chroot/, so
# this is usually a no-op; keep it tolerant (the EXIT trap also detaches).
umount chroot/inject/bundle 2>/dev/null || true
# Drop the empty mount-point dirs so they don't land in the squashfs.
rmdir chroot/inject/bundle chroot/inject 2>/dev/null || true
trap - EXIT

# --- pass 1: RAW hdd image (auto/config default --binary-image hdd) ---------
lb binary
cp -f live-image-amd64.img "$IMG_OUT"

# --- pass 2: hybrid ISO (re-config with a later --binary-image duplicate) ---
lb config "${cfg_args[@]+"${cfg_args[@]}"}" --binary-image iso-hybrid
# NOT `lb binary --force`: --force re-runs binary_chroot, which swaps the
# chroot tree again (pass 1 already moved chroot -> chroot/chroot), nesting the
# tree and corrupting the build. Instead delete only the stage files of the
# binary stages whose output depends on the image type. binary_chroot and
# binary_rootfs stay skipped (the squashfs is image-type-agnostic);
# binary_iso/binary_grub-efi created no stage file in pass 1 (they early-exit
# on image type hdd) so they run now.
rm -f .build/binary_syslinux .build/binary_grub_cfg .build/binary_checksums
lb binary
cp -f live-image-amd64.hybrid.iso "$ISO_OUT"

# --- persistence partition on the RAW image ----------------------------------
# live-build 20230502 does not create one; Tasks 6/7 need it inside the .img.
# Grow the disk, append one partition filling the new space, ext4 label
# `persistence` (live-boot's default search label), seeded with
# /persistence.conf AT THE PARTITION ROOT — live-boot reads the config there,
# NOT at /conf/persistence.conf (Task 6 boots proved /conf is inert).
truncate -s "+${PERSIST_SIZE_GB}G" "$IMG_OUT"
NPARTS="$(sfdisk -d "$IMG_OUT" | grep -c 'start=' || true)"
PNUM="$((NPARTS + 1))"
# sfdisk script mode, not scripted fdisk: fdisk's interactive prompts are
# unreliable over a pipe (empty answers get re-prompted differently across
# util-linux versions). Dump the current table, append one line covering
# exactly the free space just added, write the whole table back.
TOTAL_SECTORS=$(( $(stat -c%s "$IMG_OUT") / 512 ))
PREV_LINE="$(sfdisk -d "$IMG_OUT" | grep "^${IMG_OUT}${NPARTS} :")"
PREV_START="$(printf '%s' "$PREV_LINE" | sed -E 's/.*start= *([0-9]+).*/\1/')"
PREV_SIZE="$(printf '%s' "$PREV_LINE" | sed -E 's/.*size= *([0-9]+).*/\1/')"
NEW_START=$((PREV_START + PREV_SIZE))
NEW_SIZE=$((TOTAL_SECTORS - NEW_START))
( sfdisk -d "$IMG_OUT" | grep 'start='; echo "start=${NEW_START}, size=${NEW_SIZE}, id=0x83" ) | sfdisk "$IMG_OUT"
# No udev in the container -> no auto partition nodes; attach the new partition
# by byte offset instead (parsed from the fresh partition table).
PLINE="$(sfdisk -d "$IMG_OUT" | grep "^${IMG_OUT}${PNUM} :")"
PSTART="$(printf '%s' "$PLINE" | sed -E 's/.*start= *([0-9]+).*/\1/')"
PSIZE="$(printf '%s' "$PLINE" | sed -E 's/.*size= *([0-9]+).*/\1/')"
LOOP="$(losetup -f --show -o $((PSTART * 512)) --sizelimit $((PSIZE * 512)) "$IMG_OUT")"
persist_cleanup() { umount /mnt/ares-persist 2>/dev/null || true; losetup -d "$LOOP" 2>/dev/null || true; }
trap persist_cleanup EXIT
mkfs.ext4 -q -F -L persistence "$LOOP"
mkdir -p /mnt/ares-persist
mount "$LOOP" /mnt/ares-persist
grep -vE '^[[:space:]]*(#|$)' /work/usb/live-build/config/persistence.conf \
	> /mnt/ares-persist/persistence.conf
sync
umount /mnt/ares-persist
losetup -d "$LOOP"
trap - EXIT

# --- hand ownership back to the host user -------------------------------------
chown -R "${HOST_UID}:${HOST_GID}" "/work/${BUILD_REL}" "$IMG_OUT" "$ISO_OUT"
echo "CONTAINER-BUILD-OK flavor=${FLAVOR} version=${VERSION}"
CONTAINER_EOF

# FLAVOR/VERSION/SUFFIX/BUILD_REL etc. are passed to the container via -e; the
# heredoc is quoted so they stay literal until container runtime.

echo "==> building flavor=$FLAVOR version=$VERSION persist=${PERSIST_SIZE_GB}G bundle=$BUNDLE"
echo "==> build dir: $BUILD_REL (logs: docker stdout; artifacts land in dist/)"

# Drop this flavor's stale artifacts BEFORE building: a failed run must never
# leave old-but-checksummed artifacts behind (SHA256SUMS-live is regenerated
# only on success, so stale files would ship with valid-looking checksums).
rm -f "dist/ares-live-${VERSION}${SUFFIX}.img" "dist/ares-live-${VERSION}${SUFFIX}.iso"

docker run --rm --privileged \
	-v "$REPO:/work" \
	-v "$BUNDLE:/inject/bundle:ro" \
	-e FLAVOR="$FLAVOR" \
	-e VERSION="$VERSION" \
	-e SUFFIX="$SUFFIX" \
	-e PERSIST_SIZE_GB="$PERSIST_SIZE_GB" \
	-e BUILD_REL="$BUILD_REL" \
	-e HOST_UID="$(id -u)" \
	-e HOST_GID="$(id -g)" \
	-e SOURCE_DATE_EPOCH="$(date +%s)" \
	debian:12 \
	bash "/work/${BUILD_REL}/.container-build.sh"

IMG="dist/ares-live-${VERSION}${SUFFIX}.img"
ISO="dist/ares-live-${VERSION}${SUFFIX}.iso"
for a in "$IMG" "$ISO"; do
	if [ ! -s "$a" ]; then
		echo "build_image.sh: expected artifact $a is missing or empty" >&2
		exit 1
	fi
done

# Regenerate SHA256SUMS-live over every ares-live artifact (one line per file).
( cd dist && sha256sum ares-live-*.img ares-live-*.iso > SHA256SUMS-live )

echo "==> done:"
ls -l "$IMG" "$ISO" dist/SHA256SUMS-live
