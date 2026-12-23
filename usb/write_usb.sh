#!/usr/bin/env bash
# write_usb.sh — guarded writer for the Ares live USB image.
#
# Default (system-region) mode writes ONLY the image bytes up to the END of the
# last NON-persistence partition, computed from the image's own partition table
# (sfdisk -d + ext4 superblock label probe). The stick's existing `persistence`
# partition therefore survives a reflash untouched. On a first write (no
# persistence filesystem beyond the system region) a persistence partition is
# created in the remaining space, formatted `mkfs.ext4 -L persistence` and
# seeded with /persistence.conf AT THE PARTITION ROOT (live-boot only reads
# the medium-root path, NOT /conf/persistence.conf; union lines from
# usb/live-build/config/persistence.conf).
#
# --full writes the whole image (image's own persistence partition included).
# --dry-run prints the planned commands and writes nothing.
#
# Guards: target must exist, be a block device, not be mounted, and look like
# removable USB media (ID_DRIVE_MEDIA_FLASH=1 or /sys/block/<dev>/removable=1)
# unless --force-removable-check-override is given (loud warning; loop-device
# tests only). The device path must be typed to confirm. Refusals exit 2.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PCONF_SRC="${PCONF_SRC:-$REPO_ROOT/usb/live-build/config/persistence.conf}"

FULL=0 DRYRUN=0 OVERRIDE=0 IMAGE="" DEV=""
ORIG_ARGS=("$@")   # must be captured BEFORE the parse loop shifts them away

usage() {
  cat <<'EOF'
Usage: write_usb.sh [options] <device>
  --full                            write the entire image (replaces persistence)
  --dry-run                         print planned commands, write nothing
  --image PATH                      image to write (default: newest dist/ares-live-*.img, non-smoke)
  --force-removable-check-override  proceed on non-removable targets (TEST ONLY: loop devices)
  -h, --help                        this help
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --full) FULL=1 ;;
    --dry-run) DRYRUN=1 ;;
    --force-removable-check-override) OVERRIDE=1 ;;
    --image) shift; IMAGE="${1:-}" ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "ERROR: unknown option: $1" >&2; usage >&2; exit 1 ;;
    *) DEV="$1" ;;
  esac
  shift
done
[ -n "$DEV" ]   || { usage >&2; exit 1; }
[ -n "$IMAGE" ] || IMAGE="$(ls -1t "$REPO_ROOT"/dist/ares-live-*.img 2>/dev/null | grep -v -- '-smoke' | head -n1 || true)"
[ -n "$IMAGE" ] && [ -f "$IMAGE" ] || { echo "ERROR: image not found (pass --image)" >&2; exit 1; }

refuse() { echo "REFUSED: $*" >&2; exit 2; }

IMG_BYTES=$(stat -c %s "$IMAGE")

# ---- self-elevate (dd/mkfs/mount need root; dry-run does not) ---------------
if [ "$DRYRUN" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
  exec sudo "$0" "${ORIG_ARGS[@]}"
fi

# ---- failure cleanup --------------------------------------------------------
# If the first-write tail path dies after mounting (mkfs/mount/seed failure),
# never leave a mounted persistence partition or a temp mountpoint behind.
# (The writer never attaches loop devices itself; nothing else to detach.)
MNT=""
cleanup_mount() {
  if [ -n "$MNT" ]; then
    umount "$MNT" 2>/dev/null || true
    rmdir "$MNT" 2>/dev/null || true
  fi
}
trap cleanup_mount EXIT

# ---- guards -----------------------------------------------------------------
[ -b "$DEV" ] || refuse "$DEV is not an existing block device"

if [ -n "$(lsblk -rn -o MOUNTPOINT "$DEV" 2>/dev/null | tr -d '[:space:]')" ]; then
  refuse "$DEV (or one of its partitions) is mounted. Unmount it first."
fi

BASE="$(basename "$DEV")"
removable_ok=0
if udevadm info -q property -n "$DEV" 2>/dev/null | grep -qx 'ID_DRIVE_MEDIA_FLASH=1'; then
  removable_ok=1
fi
if [ "$(cat "/sys/block/$BASE/removable" 2>/dev/null || true)" = "1" ]; then
  removable_ok=1
fi
if [ "$removable_ok" -eq 0 ]; then
  if [ "$OVERRIDE" -eq 1 ]; then
    echo "WARNING: ==============================================================="
    echo "WARNING: $DEV is NOT detected as removable USB media."
    echo "WARNING: Proceeding ONLY because --force-removable-check-override was given."
    echo "WARNING: That escape hatch exists for loop-device tests. NEVER use it to"
    echo "WARNING: point this tool at a real internal disk. Double-check the target."
    echo "WARNING: ==============================================================="
  else
    refuse "$DEV is not removable USB media (no ID_DRIVE_MEDIA_FLASH=1, removable=0). (Loop-device test escape hatch: --force-removable-check-override)"
  fi
fi

# ---- system region from the image's own partition table ---------------------
# ext4 superblock sits at partition offset +1024; s_magic at +56 (abs +1080),
# s_volume_name at +120 (abs +1144), 16 bytes.
ext4_label() { # $1 = file/dev, $2 = partition start in bytes; prints label or nothing
  local magic
  magic="$(dd if="$1" bs=1 skip=$(( $2 + 1080 )) count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')"
  [ "$magic" = "53ef" ] || return 0
  dd if="$1" bs=1 skip=$(( $2 + 1144 )) count=16 2>/dev/null | tr -d '\0'
}

# sfdisk -d lines -> "start size" pairs (sectors)
part_pairs() { sed -n 's/.*start= *\([0-9]*\), *size= *\([0-9]*\).*/\1 \2/p'; }

SYS_END=0
HAVE_PERSIST=0
while read -r pstart psize; do
  [ -n "$pstart" ] || continue
  lab="$(ext4_label "$IMAGE" $(( pstart * 512 )) || true)"
  if [ "$lab" = "persistence" ]; then
    HAVE_PERSIST=1
  else
    end=$(( pstart + psize ))
    [ "$end" -gt "$SYS_END" ] && SYS_END=$end
  fi
done < <(sfdisk -d "$IMAGE" 2>/dev/null | part_pairs)

if [ "$HAVE_PERSIST" -eq 0 ]; then
  SYS_BYTES=$IMG_BYTES
  SYS_END=$(( IMG_BYTES / 512 ))
  echo "WARNING: image has no 'persistence'-labeled partition; system region = whole image." >&2
  echo "WARNING: any persistence partition on the target will be overwritten." >&2
else
  SYS_BYTES=$(( SYS_END * 512 ))
fi
# NOTE (deviation from "round down to 4M" ruling, documented in task report):
# rounding the boundary DOWN to 4M would truncate the last system partition
# (real image: 833,669,376 B is not 4M-multiple -> ~3.2 MB of the system
# partition lost -> unbootable). We write the EXACT sector-aligned boundary with
# bs=4M blocks; it never crosses into the persistence partition, which is the
# ruling's actual safety intent.

DEV_BYTES=$(blockdev --getsize64 "$DEV" 2>/dev/null || stat -c %s "$DEV")
DEV_SECTORS=$(( DEV_BYTES / 512 ))

if [ "$FULL" -eq 1 ]; then
  WRITE_BYTES=$IMG_BYTES
  MODE="full"
  if [ "$DEV_BYTES" -lt "$IMG_BYTES" ]; then
    refuse "--full needs a target at least as large as the image: $DEV_BYTES < $IMG_BYTES bytes (would fail mid-write and leave a half-written stick)"
  fi
else
  WRITE_BYTES=$SYS_BYTES
  MODE="system-region"
  if [ "$DEV_SECTORS" -lt $(( SYS_END + 262144 )) ]; then
    refuse "target ($DEV_BYTES bytes) too small for system region ($SYS_BYTES B) + >=128 MiB persistence"
  fi
fi

DD_CMD=(dd if="$IMAGE" of="$DEV" bs=4M conv=notrunc status=progress)
if [ "$MODE" = "system-region" ]; then
  DD_CMD=(dd if="$IMAGE" of="$DEV" bs=4M count="$WRITE_BYTES" iflag=count_bytes oflag=count_bytes conv=notrunc status=progress)
fi

part_node() { # $1 = dev, $2 = partition number; picks whichever node exists
  if [ -b "${1}$2" ]; then printf '%s%s\n' "$1" "$2"; else printf '%sp%s\n' "$1" "$2"; fi
}

refresh_parts() { partx -u "$DEV" 2>/dev/null || partprobe "$DEV" 2>/dev/null || true; }

# ---- dry-run ----------------------------------------------------------------
if [ "$DRYRUN" -eq 1 ]; then
  echo "DRY-RUN (nothing written)"
  echo "target: $DEV ($DEV_BYTES bytes)  mode: $MODE  image: $IMAGE ($IMG_BYTES bytes)"
  echo "planned dd: ${DD_CMD[*]}"
  if [ "$MODE" = "system-region" ]; then
    echo "planned: refresh partition table; if no ext4 'persistence' filesystem exists beyond sector $SYS_END:"
    echo "  sfdisk: create partition at start=$(( (SYS_END + 2047) / 2048 * 2048 )) filling device, type 83"
    echo "  mkfs.ext4 -L persistence; seed /persistence.conf (partition root) from $PCONF_SRC"
  fi
  exit 0
fi

# ---- confirm ----------------------------------------------------------------
echo "TARGET: $DEV ($DEV_BYTES bytes)"
echo "IMAGE:  $IMAGE ($IMG_BYTES bytes)"
echo "MODE:   $MODE (will write $WRITE_BYTES bytes)"
read -r -p "Type the device path '$DEV' to confirm: " ans
[ "$ans" = "$DEV" ] || { echo "Aborted (confirmation did not match)."; exit 1; }

# ---- write ------------------------------------------------------------------
echo "Writing $MODE region: $WRITE_BYTES bytes -> $DEV"
"${DD_CMD[@]}"
sync

if [ "$MODE" = "system-region" ]; then
  refresh_parts
  # Does a persistence filesystem already exist beyond the system region?
  persist_found=0
  while read -r pstart psize; do
    [ -n "$pstart" ] || continue
    lab="$(ext4_label "$DEV" $(( pstart * 512 )) || true)"
    if [ "$lab" = "persistence" ]; then persist_found=1; break; fi
  done < <(sfdisk -d "$DEV" 2>/dev/null | part_pairs)

  if [ "$persist_found" -eq 1 ]; then
    echo "Existing persistence partition detected beyond the system region — left untouched."
  else
    echo "No persistence filesystem beyond system region (first write?) — creating one."
    [ -f "$PCONF_SRC" ] || { echo "ERROR: persistence.conf source missing: $PCONF_SRC" >&2; exit 1; }
    PSTART=$(( (SYS_END + 2047) / 2048 * 2048 ))
    # keep partitions ending at or before PSTART, drop any dead tail entries
    # (e.g. the image's own 2 GiB p2 on a bigger stick), append a filling one
    {
      sfdisk -d "$DEV" 2>/dev/null | grep -vE 'start=' || true
      sfdisk -d "$DEV" 2>/dev/null | grep -E 'start=' | awk -v lim="$PSTART" '
        { s=-1; z=0
          if (match($0, /start= *[0-9]+/)) { t=substr($0,RSTART,RLENGTH); gsub(/[^0-9]/,"",t); s=t+0 }
          if (match($0, /size= *[0-9]+/))  { t=substr($0,RSTART,RLENGTH); gsub(/[^0-9]/,"",t); z=t+0 }
          if (s >= 0 && s + z <= lim) print }'
      echo "start=$PSTART, type=83"
    } | sfdisk "$DEV" >/dev/null
    refresh_parts
    NPART=$(( $(sfdisk -d "$DEV" 2>/dev/null | grep -cE 'start=') ))
    NODE="$(part_node "$DEV" "$NPART")"
    [ -b "$NODE" ] || { echo "ERROR: expected partition node $NODE missing after sfdisk" >&2; exit 1; }
    mkfs.ext4 -q -L persistence "$NODE"
    MNT="$(mktemp -d)"
    mount "$NODE" "$MNT"
    # live-boot reads /persistence.conf at the persistence filesystem ROOT
    # (persistence_list is hardcoded in its 0001-init-vars.sh; /conf/ is inert).
    grep -vE '^[[:space:]]*(#|$)' "$PCONF_SRC" > "$MNT/persistence.conf"
    sync
    umount "$MNT"
    rmdir "$MNT"
    MNT=""   # success: nothing for the EXIT trap to clean
    echo "Created persistence partition $NODE (start sector $PSTART, fills remaining space) and seeded /persistence.conf at the partition root."
  fi
fi

sync
echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true
echo "DONE: wrote $WRITE_BYTES bytes to $DEV (mode=$MODE, image=$(basename "$IMAGE"))"
