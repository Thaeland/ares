#!/usr/bin/env bash
# install-ares-usb.sh — one-command Ares live USB installer.
#
# Designed to run via `curl -fsSL <url> | bash` AND as a plain script from a
# repo checkout. Because the script body may arrive on stdin, ALL interactive
# reads come from ${ARES_TTY:-/dev/tty}, never stdin.
#
# Flow: prereqs -> (self-elevate) -> pick artifact flavor -> pick target disk
# -> typed-path confirm -> download+verify (or local file verify) -> invoke the
# proven writer usb/write_usb.sh (write logic is NOT reimplemented here) ->
# optional tailscale.key FAT pre-seed -> summary with first-boot steps.
#
# Safety model (also valid inside WSL2, where there is no udev database and
# /sys/block/*/removable is unreliable for USB passthrough):
#   (a) a disk with ANY mounted partition is never listed and never accepted,
#   (b) the disk containing / is never listed and never accepted,
#   (c) the exact device path must be typed to confirm (--yes skips this and
#       is for automation only),
#   (d) write_usb.sh's removable-media guard is bypassed via
#       --force-removable-check-override ONLY when udev gives no
#       ID_DRIVE_MEDIA_FLASH/ID_BUS=usb evidence at all AND (a)+(b) passed;
#       the reason is printed.
#
# Test-only hooks (documented, harmless in production):
#   ARES_CACHE           cache dir (default: ~/.cache/ares-usb)
#   ARES_TTY             interactive tty (default: /dev/tty)
#   ARES_TEST_NO_VFAT=1  simulate a missing mkfs.vfat
#   ARES_TEST_INCLUDE_LOOPS=1  list loop devices as candidates
set -euo pipefail

SCRIPT_SRC="${BASH_SOURCE[0]:-}"
if [ -n "$SCRIPT_SRC" ] && [ -f "$SCRIPT_SRC" ]; then
  SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_SRC")" && pwd)"
else
  SCRIPT_DIR=""   # piped via `curl | bash`
fi

RELEASE_REPO="Thaeland/ares"
RELEASE_TAG="usb-live-5.5.7"
DEFAULT_BASE="https://github.com/$RELEASE_REPO/releases/download/$RELEASE_TAG"
KEY_SECTORS=32768   # 16 MiB FAT32 tailscale.key partition

URL_OVERRIDE="" FILE_SRC="" DEVICE="" FLAVOR="" RELEASE_GIVEN=""
FULL=0 YES=0 DRYRUN=0 LIST_ONLY=0 TSKEY=""
ORIG_ARGS=("$@")

usage() {
  cat <<'EOF'
Usage: install-ares-usb.sh [options]
  --url <base-url>        asset base URL (default: GitHub release usb-live-5.5.7)
  --file <img|iso|gz>     local artifact instead of downloading
  --release <tag>         release tag to pull from (default: usb-live-5.5.7)
  --flavor img|iso        skip the flavor question (img=BIOS/MBR-only, iso=hybrid)
  --device /dev/sdX       skip the disk picker (safety checks still apply)
  --tailscale-key <key>   pre-seed this tskey-... auth key on a FAT partition
  --full                  pass --full to the writer (erases persistence)
  --yes                   skip the typed-path confirmation (AUTOMATION ONLY)
  --dry-run               print the whole plan, write nothing
  --list-disks            print candidate disks and exit
  -h, --help              this help
Non-interactive: --device + --flavor + a source => zero prompts (typed-path
confirm still required unless --yes).
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --url) shift; URL_OVERRIDE="${1:-}" ;;
    --file) shift; FILE_SRC="${1:-}" ;;
    --release) shift; RELEASE_GIVEN="${1:-}" ;;
    --flavor) shift; FLAVOR="${1:-}" ;;
    --device) shift; DEVICE="${1:-}" ;;
    --tailscale-key) shift; TSKEY="${1:-}" ;;
    --full) FULL=1 ;;
    --yes) YES=1 ;;
    --dry-run) DRYRUN=1 ;;
    --list-disks) LIST_ONLY=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "ERROR: unknown option: $1" >&2; usage >&2; exit 1 ;;
    *) echo "ERROR: unexpected argument: $1" >&2; usage >&2; exit 1 ;;
  esac
  shift
done

[ -n "$RELEASE_GIVEN" ] && RELEASE_TAG="$RELEASE_GIVEN"
VERSION="${ARES_VERSION:-${RELEASE_TAG#usb-live-}}"
# Recompute after --release so a custom tag swaps through the whole URL.
DEFAULT_BASE="https://github.com/$RELEASE_REPO/releases/download/$RELEASE_TAG"
BASE_URL="${URL_OVERRIDE:-$DEFAULT_BASE}"
BASE_URL="${BASE_URL%/}"
SELF_URL="$BASE_URL/install-ares-usb.sh"
CACHE="${ARES_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/ares-usb}"
case "$FLAVOR" in ""|img|iso) ;; *) echo "ERROR: --flavor must be img or iso" >&2; exit 1 ;; esac
[ -z "$FILE_SRC" ] || [ -f "$FILE_SRC" ] || { echo "ERROR: --file not found: $FILE_SRC" >&2; exit 1; }

refuse() { echo "REFUSED: $*" >&2; exit 2; }
die()    { echo "ERROR: $*" >&2; exit 1; }

# All interactive reads come from the tty, never stdin (curl | bash safety).
# The tty is opened ONCE on fd 9 so consecutive prompts consume consecutive
# lines (a real tty does this inherently; a scripted regular-file fixture needs
# the persistent fd to behave the same). NOTE: the 2>/dev/null must live on a
# group, not on the bare `exec` — a bare exec would apply it PERMANENTLY and
# silence all script stderr.
if ! { exec 9< "${ARES_TTY:-/dev/tty}"; } 2>/dev/null; then
  echo "WARNING: cannot open ${ARES_TTY:-/dev/tty} for input; interactive prompts will fail." >&2
fi
ANS=""
ask() { # $1 = prompt; sets ANS; returns 1 if no tty input available
  ANS=""
  IFS= read -r -p "$1" ANS <&9 2>/dev/null
}

have() { # mkfs.vfat availability probe with test hook
  [ -n "${ARES_TEST_NO_VFAT:-}" ] && return 1
  command -v "$1" >/dev/null 2>&1
}
need() { command -v "$1" >/dev/null 2>&1 || die "required tool not found: $1"; }

# ---- 1. prereqs --------------------------------------------------------------
need sha256sum; need sfdisk; need mkfs.ext4; need lsblk; need blkid
need findmnt; need partx; need blockdev; need gunzip
command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 \
  || die "need curl or wget"
if ! have mkfs.vfat; then
  echo "WARNING: mkfs.vfat not found (install dosfstools) — the tailscale.key pre-seed step will be skipped. Everything else works."
fi

# ---- list-disks mode (read-only) ---------------------------------------------
ROOT_DISK=""
root_disk() {
  local src disk
  src="$(findmnt -no SOURCE / 2>/dev/null | head -1 | sed 's/\[.*//')"
  [ -n "$src" ] && [ -b "$src" ] || { printf '\n'; return 0; }
  disk="$(lsblk -no PKNAME "$src" 2>/dev/null | head -1)"
  if [ -n "$disk" ]; then printf '/dev/%s\n' "$disk"; else printf '%s\n' "$src"; fi
}
ROOT_DISK="$(root_disk)"

CANDS=()
list_disks() {
  local n size model parts rd
  rd="$ROOT_DISK"
  echo "Candidate disks (excludes loop/ram/zram, disks with mounted partitions, and the disk containing / — that one is never offered):"
  local i=0
  for d in /sys/block/*; do
    n="$(basename "$d")"
    case "$n" in loop*|ram*|zram*)
      [ -n "${ARES_TEST_INCLUDE_LOOPS:-}" ] || continue ;;
    esac
    [ "/dev/$n" = "$rd" ] && continue
    lsblk -rn -o MOUNTPOINT "/dev/$n" 2>/dev/null | grep -q '[^[:space:]]' && continue
    size="$(lsblk -dno SIZE "/dev/$n" 2>/dev/null | head -1 || true)"
    [ -b "/dev/$n" ] || continue
    model="$(lsblk -dno MODEL "/dev/$n" 2>/dev/null | sed 's/^ *//;s/ *$//' || true)"
    parts="$(lsblk -rn -o NAME,SIZE "/dev/$n" 2>/dev/null | tail -n +2 | awk '{printf "%s(%s) ", $1, $2}' || true)"
    i=$((i+1)); CANDS+=("/dev/$n")
    printf '  [%d] /dev/%-12s %8s  %-24s parts: %s\n' "$i" "$n" "$size" "${model:--}" "${parts:-(none)}"
  done
  [ "$i" -gt 0 ] || echo "  (no candidate disks found)"
}
if [ "$LIST_ONLY" -eq 1 ]; then list_disks; exit 0; fi

# ---- self-elevate (sfdisk/dd/mkfs/mount need root; dry-run does not) ---------
if [ "$DRYRUN" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
  if [ -f "${SCRIPT_SRC:-}" ]; then
    exec sudo env ARES_CACHE="$CACHE" ARES_TTY="${ARES_TTY:-/dev/tty}" bash "$SCRIPT_SRC" "${ORIG_ARGS[@]}"
  elif [ -n "$FILE_SRC" ]; then
    die "not root, running via curl|bash with --file: cannot self-elevate. Save the script and run: sudo bash install-ares-usb.sh ..."
  else
    # re-fetch through sudo (curl|bash case); wget-only hosts should save the script first
    command -v curl >/dev/null 2>&1 || die "not root and curl missing for the sudo re-fetch; save the script and run it with sudo"
    exec sudo env ARES_CACHE="$CACHE" ARES_TTY="${ARES_TTY:-/dev/tty}" \
      bash -c 'curl -fsSL "$1" | bash -s -- "${@:2}"' _ "$SELF_URL" "${ORIG_ARGS[@]}"
  fi
fi
mkdir -p "$CACHE"

# ---- 2. flavor question (chooses which asset to fetch) -----------------------
NONINTER=0
{ [ -n "$DEVICE" ] && { [ -n "$FLAVOR" ] || [ -n "$FILE_SRC" ]; }; } && NONINTER=1

if [ -n "$FILE_SRC" ]; then
  FLAVOR="file"
elif [ -z "$FLAVOR" ]; then
  echo "Is the target PC UEFI-only (no legacy/CSM boot)? [y/N]"
  echo "Reality: the raw .img is BIOS/MBR-only; the .iso is hybrid (boots UEFI and BIOS)."
  ask "> " || die "no interactive terminal; pass --flavor img|iso"
  case "$ANS" in
    [yY]*) FLAVOR="iso" ;;
    *)
      echo "Which artifact?"
      echo "  [1] .img  — BIOS/legacy (MBR) boot only"
      echo "  [2] .iso  — hybrid: boots UEFI and BIOS"
      ask "[2]: " || die "no interactive terminal; pass --flavor img|iso"
      case "$ANS" in 1) FLAVOR="img" ;; *) FLAVOR="iso" ;; esac ;;
  esac
fi

# Artifact names. GitHub's 2 GiB per-asset cap means the release carries the
# raw image gzipped; SHA256SUMS-release covers the DECOMPRESSED file.
if [ "$FLAVOR" = "file" ]; then
  ARTIFACT="$FILE_SRC"
  SRC_DESC="local file: $FILE_SRC"
elif [ "$FLAVOR" = "iso" ]; then
  ASSET="ares-live-$VERSION.iso"
  SUM_NAME="$ASSET"
  DL_PATH="$CACHE/$ASSET"
  ARTIFACT="$DL_PATH"
  SRC_DESC="release $RELEASE_TAG: $BASE_URL/$ASSET"
else
  ASSET="ares-live-$VERSION.img.gz"
  SUM_NAME="ares-live-$VERSION.img"
  DL_PATH="$CACHE/$ASSET"
  ARTIFACT="$CACHE/ares-live-$VERSION.img"
  SRC_DESC="release $RELEASE_TAG: $BASE_URL/$ASSET (gunzipped to $SUM_NAME before checksum)"
fi

# ---- 3. target disk ----------------------------------------------------------
pick_device() {
  local rd ans
  rd="$ROOT_DISK"
  CANDS=()
  list_disks
  [ "${#CANDS[@]}" -gt 0 ] || refuse "no candidate disks (refusing to guess)"
  ask "Pick a disk by number [1-${#CANDS[@]}]: " || refuse "no interactive terminal; pass --device /dev/sdX"
  ans="$ANS"
  case "$ans" in (*[!0-9]*|'') refuse "invalid selection: '$ans'" ;; esac
  [ "$ans" -ge 1 ] && [ "$ans" -le "${#CANDS[@]}" ] || refuse "selection out of range: $ans"
  DEV="${CANDS[$((ans-1))]}"
}

if [ -n "$DEVICE" ]; then
  DEV="$DEVICE"
else
  pick_device
fi

# Safety checks apply no matter how the device was chosen.
[ -b "$DEV" ] || refuse "$DEV is not an existing block device"
[ "$DEV" != "$ROOT_DISK" ] || refuse "$DEV is the disk containing / — never a write target"
if lsblk -rn -o MOUNTPOINT "$DEV" 2>/dev/null | grep -q '[^[:space:]]'; then
  refuse "$DEV (or one of its partitions) is mounted. Unmount it first."
fi
DEV_BYTES="$(blockdev --getsize64 "$DEV" 2>/dev/null || stat -c %s "$DEV")"
DEV_MODEL="$(lsblk -dno MODEL "$DEV" 2>/dev/null | sed 's/^ *//;s/ *$//' || true)"

# Removable-evidence check (WSL2-aware; see header).
OVR=()
UDEV_EVIDENCE="$(udevadm info -q property -n "$DEV" 2>/dev/null | grep -E '^(ID_DRIVE_MEDIA_FLASH=1|ID_BUS=usb)$' | head -1 || true)"
if [ -z "$UDEV_EVIDENCE" ]; then
  echo "NOTE: no udev USB/flash evidence for $DEV (neither ID_DRIVE_MEDIA_FLASH=1 nor ID_BUS=usb is reported)."
  echo "NOTE: expected inside WSL2: no udev database, and /sys/block/*/removable is unreliable for USB passthrough."
  echo "NOTE: safety rests on: (a) $DEV has no mounted partitions, (b) $DEV does not contain /, (c) the typed-path confirmation."
  echo "NOTE: passing --force-removable-check-override to write_usb.sh for exactly these reasons."
  OVR=(--force-removable-check-override)
fi

# Resolve the writer: repo copy when run from a checkout, else release asset.
if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/write_usb.sh" ]; then
  WUSB="$SCRIPT_DIR/write_usb.sh"
else
  WUSB="$CACHE/write_usb.sh"
fi

# ---- dry-run: print the plan, write nothing ----------------------------------
if [ "$DRYRUN" -eq 1 ]; then
  echo "DRY-RUN — planned actions (nothing will be written):"
  echo "  source:   $SRC_DESC"
  echo "  sums:     $BASE_URL/SHA256SUMS-release (verified after download/decompression)"
  echo "  artifact: $ARTIFACT"
  echo "  target:   $DEV ($DEV_BYTES bytes, model: ${DEV_MODEL:--})"
  [ "${#OVR[@]}" -gt 0 ] && echo "  writer:   $WUSB ${OVR[*]+"${OVR[*]}"}"
  echo "  write:    bash $WUSB --image $ARTIFACT${FULL:+ --full} $DEV   (system-region unless --full)"
  if [ -n "$TSKEY" ]; then
    echo "  key:      append/reuse 16 MiB FAT32 partition labeled ARESKEY, write tailscale.key at its root"
  else
    echo "  key:      tailscale.key pre-seed: skipped"
  fi
  echo "  next:     disable Secure Boot first, then boot from the stick (see docs/portable-ares.md §3)"
  exit 0
fi

# ---- typed-path confirmation --------------------------------------------------
echo "TARGET: $DEV ($DEV_BYTES bytes, model: ${DEV_MODEL:--})"
echo "SOURCE: $SRC_DESC"
if [ "$YES" -eq 1 ]; then
  echo "--yes given: SKIPPING the typed-path confirmation (automation only — you own this risk)."
else
  echo "This will ERASE the system region of $DEV (persistence is preserved by default)."
  ask "Type the device path '$DEV' to confirm: " || die "no interactive terminal; pass --device + --yes for automation"
  [ "$ANS" = "$DEV" ] || { echo "Aborted (confirmation did not match '$DEV')."; exit 1; }
fi

# ---- 4. fetch + verify --------------------------------------------------------
fetch() { # url dest  (resume-capable)
  if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 -C - -o "$2" "$1"
  else
    wget -c -O "$2" "$1"
  fi
}
verify_sum() { # file asset-name sums-file ; prints its own error on failure
  local expected actual
  expected="$(awk -v n="$2" '$2==n || $2=="*"n {print $1; exit}' "$3" 2>/dev/null)"
  [ -n "$expected" ] || { echo "ERROR: '$2' not listed in $(basename "$3") — cannot verify checksum." >&2; return 1; }
  actual="$(sha256sum "$1" | cut -d' ' -f1)"
  if [ "$expected" != "$actual" ]; then
    echo "CHECKSUM MISMATCH for $2" >&2
    echo "  expected: $expected" >&2
    echo "  actual:   $actual" >&2
    echo "Refusing to write an unverified artifact." >&2
    return 1
  fi
  echo "checksum OK: $2 ($actual)"
}

if [ "$FLAVOR" = "file" ]; then
  if [ "${FILE_SRC##*.}" = "gz" ]; then
    ARTIFACT="$CACHE/$(basename "${FILE_SRC%.gz}")"
    [ -f "$ARTIFACT" ] || gunzip -c "$FILE_SRC" > "$ARTIFACT"
  fi
  SUM_NAME="$(basename "${ARTIFACT%.gz}")"
  SUMS=""
  for f in "$(dirname "$FILE_SRC")"/SHA256SUMS* \
           "$(dirname "$FILE_SRC")"/sha256sums*; do
    [ -f "$f" ] && { SUMS="$f"; break; }
  done
  if [ -n "$SUMS" ]; then
    echo "Verifying $FILE_SRC against sibling $SUMS"
    verify_sum "$ARTIFACT" "$SUM_NAME" "$SUMS" || die "checksum verification failed for $FILE_SRC"
  else
    echo "WARNING: no SHA256SUMS* sibling next to $FILE_SRC — skipping checksum verification."
    echo "WARNING: verify the artifact yourself before trusting the stick."
  fi
else
  SUMS="$CACHE/SHA256SUMS-release"
  fetch "$BASE_URL/SHA256SUMS-release" "$SUMS" || die "download failed: $BASE_URL/SHA256SUMS-release"
  if [ -f "$ARTIFACT" ] && verify_sum "$ARTIFACT" "$SUM_NAME" "$SUMS" >/dev/null 2>&1; then
    echo "cached artifact already verified: $ARTIFACT"
  else
    echo "Downloading $BASE_URL/$ASSET -> $DL_PATH (resume enabled)"
    fetch "$BASE_URL/$ASSET" "$DL_PATH" || die "download failed: $BASE_URL/$ASSET"
    if [ "$FLAVOR" = "img" ]; then
      gunzip -c "$DL_PATH" > "$ARTIFACT" || die "gunzip failed: $DL_PATH"
    fi
    if ! verify_sum "$ARTIFACT" "$SUM_NAME" "$SUMS"; then
      if [ "$FLAVOR" = "img" ]; then
        echo "checksum failed — discarding possibly-resumed download and retrying fresh" >&2
        rm -f "$DL_PATH"
        fetch "$BASE_URL/$ASSET" "$DL_PATH" || die "download failed on retry: $BASE_URL/$ASSET"
        gunzip -c "$DL_PATH" > "$ARTIFACT" || die "gunzip failed: $DL_PATH"
        verify_sum "$ARTIFACT" "$SUM_NAME" "$SUMS" || die "checksum verification failed for $ASSET (after fresh download)"
      else
        die "checksum verification failed for $ASSET"
      fi
    fi
  fi
fi

# ---- writer availability (downloaded copy needs a persistence.conf source) ---
if [ "$WUSB" = "$CACHE/write_usb.sh" ] && [ ! -f "$WUSB" ]; then
  fetch "$BASE_URL/write_usb.sh" "$WUSB" || die "download failed: $BASE_URL/write_usb.sh (attach it to the release, or run from a checkout)"
  if [ -f "$SUMS" ] && awk -v n write_usb.sh '$2==n || $2=="*"n {f=1} END{exit !f}' "$SUMS"; then
    verify_sum "$WUSB" write_usb.sh "$SUMS" || die "checksum verification failed for write_usb.sh"
  fi
fi
if [ ! -f "$WUSB" ]; then
  die "write_usb.sh not found (repo copy missing and not downloaded). Attach write_usb.sh to the release or run from a checkout."
fi
if [ "$WUSB" != "$SCRIPT_DIR/write_usb.sh" ] && [ -z "${PCONF_SRC:-}" ]; then
  # The writer seeds /persistence.conf on first write; when it was downloaded
  # standalone it has no repo next to it, so provide the canonical lines here
  # (must match usb/live-build/config/persistence.conf).
  printf '%s\n' '/home union' '/etc/NetworkManager union' '/var/lib/tailscale union' > "$CACHE/persistence.conf"
  export PCONF_SRC="$CACHE/persistence.conf"
fi

# ---- 5. write (delegate to the proven writer) ---------------------------------
WCM=(bash "$WUSB" --image "$ARTIFACT")
[ "$FULL" -eq 1 ] && WCM+=(--full)
[ "${#OVR[@]}" -gt 0 ] && WCM+=("${OVR[@]}")
WCM+=("$DEV")
echo "Invoking writer: ${WCM[*]}"
# The writer asks to type the device path on stdin; we already confirmed on
# the tty, so feed it exactly the confirmed path.
if ! printf '%s\n' "$DEV" | "${WCM[@]}"; then
  die "write_usb.sh failed — see its output above; nothing further was done."
fi

# ---- 6. optional tailscale.key pre-seed ---------------------------------------
MNT=""
cleanup_mount() {
  if [ -n "$MNT" ]; then umount "$MNT" 2>/dev/null || true; rmdir "$MNT" 2>/dev/null || true; fi
}
trap cleanup_mount EXIT

part_node() { if [ -b "${1}$2" ]; then printf '%s%s\n' "$1" "$2"; else printf '%sp%s\n' "$1" "$2"; fi; }
refresh_parts() { partx -u "$DEV" 2>/dev/null || partprobe "$DEV" 2>/dev/null || true; }

find_label_node() { # $1 = label; prints partition node of $DEV with that fs label
  local p lab
  for p in $(lsblk -rn -o NAME "$DEV" | tail -n +2); do
    lab="$(blkid -s LABEL -o value "/dev/$p" 2>/dev/null || true)"
    [ "$lab" = "$1" ] && { printf '/dev/%s\n' "$p"; return 0; }
  done
  return 1
}

seed_key() { # $1 = key
  local key="$1" anode="" dev_sectors last_end free pnode pstart nblocks nsect astart np
  if ! have mkfs.vfat; then
    echo "SKIP tailscale.key: mkfs.vfat is not available (install dosfstools). The stick is bootable; add the key later per docs/portable-ares.md §3."
    return 0
  fi
  anode="$(find_label_node ARESKEY || true)"
  if [ -n "$anode" ]; then
    echo "Existing ARESKEY partition found: $anode (reusing, no new partition)."
  else
    dev_sectors=$(( DEV_BYTES / 512 ))
    last_end="$(sfdisk -d "$DEV" 2>/dev/null | sed -n 's/.*start= *\([0-9]*\), *size= *\([0-9]*\).*/\1 \2/p' \
      | awk '{e=$1+$2; if(e>m)m=e} END{print m+0}')"
    free=$(( dev_sectors - last_end ))
    if [ "$free" -ge $(( KEY_SECTORS + 2048 )) ]; then
      astart=$(( (last_end + 2047) / 2048 * 2048 ))
      echo "Appending a 16 MiB FAT32 partition (label ARESKEY) at sector $astart (free space: $((free/2048)) MiB)."
      { sfdisk -d "$DEV" | grep -vE 'start='
        sfdisk -d "$DEV" | grep -E 'start='
        echo "start=$astart, size=$KEY_SECTORS, type=EF"
      } | sfdisk "$DEV" >/dev/null || die "sfdisk failed while appending the ARESKEY partition"
      refresh_parts
      np=$(( $(sfdisk -d "$DEV" 2>/dev/null | grep -cE 'start=') ))
      anode="$(part_node "$DEV" "$np")"
      [ -b "$anode" ] || die "expected partition node $anode missing after sfdisk"
      mkfs.vfat -F 32 -n ARESKEY "$anode" >/dev/null || die "mkfs.vfat failed on $anode"
    else
      # The persistence partition fills the stick (writer's first-write path).
      # Shrink it to its filesystem minimum to carve out the 16 MiB FAT slice.
      pnode="$(find_label_node persistence || true)"
      if [ -z "$pnode" ]; then
        echo "SKIP tailscale.key: only $((free/2048)) MiB free beyond the last partition (<16 MiB) and no 'persistence' partition to shrink. The stick is bootable; add the key later per docs/portable-ares.md §3."
        return 0
      fi
      # lsblk START is always in 512-byte sectors (the -b flag only affects
      # SIZE columns), so no byte conversion here.
      pstart=$(( $(lsblk -no START "$pnode" | head -1) ))
      echo "No free space for the key partition — shrinking the persistence filesystem ($pnode) to make room."
      e2fsck -f -y "$pnode" >/dev/null 2>&1 \
        || { echo "SKIP tailscale.key: e2fsck failed on $pnode; persistence left untouched."; return 0; }
      # "The filesystem on X is now N (Uk) blocks long." — U is the fs block
      # size in KiB (1k or 4k), so sectors = N * U * 2.
      rs_unit=""
      read -r nblocks rs_unit <<RSIZE || true
$(resize2fs -M "$pnode" 2>&1 | sed -n 's/.*is now \([0-9]*\) (\([0-9]*\)k) blocks long.*/\1 \2/p' | tail -1)
RSIZE
      { [ -n "${nblocks:-}" ] && [ -n "$rs_unit" ]; } \
        || { echo "SKIP tailscale.key: resize2fs -M did not report a shrunk size; persistence left untouched."; return 0; }
      nsect=$(( (nblocks * rs_unit * 2 + 2047) / 2048 * 2048 ))
      astart=$(( pstart + nsect ))
      if [ $(( astart + KEY_SECTORS )) -gt "$dev_sectors" ]; then
        echo "SKIP tailscale.key: even after shrinking persistence there is no room for a 16 MiB FAT slice."
        return 0
      fi
      { sfdisk -d "$DEV" | grep -vE 'start='
        sfdisk -d "$DEV" | grep -E 'start=' | awk -v ps="$pstart" -v ns="$nsect" '
          { s=-1
            if (match($0, /start= *[0-9]+/)) { t=substr($0,RSTART,RLENGTH); gsub(/[^0-9]/,"",t); s=t+0 }
            if (s == ps) sub(/size= *[0-9]+/, "size=" ns)
            print }'
        echo "start=$astart, size=$KEY_SECTORS, type=EF"
      } | sfdisk "$DEV" >/dev/null || die "sfdisk failed while shrinking persistence for the ARESKEY partition"
      refresh_parts
      np=$(( $(sfdisk -d "$DEV" 2>/dev/null | grep -cE 'start=') ))
      anode="$(part_node "$DEV" "$np")"
      [ -b "$anode" ] || die "expected partition node $anode missing after sfdisk"
      mkfs.vfat -F 32 -n ARESKEY "$anode" >/dev/null || die "mkfs.vfat failed on $anode"
    fi
  fi
  MNT="$(mktemp -d)"
  # After a partition-table rewrite udev may still be re-creating the node;
  # "Can't lookup blockdev" right after sfdisk is a race, not a hard failure.
  local mtry=0
  until mount "$anode" "$MNT" 2>/dev/null; do
    mtry=$((mtry+1))
    [ "$mtry" -ge 10 ] && die "mount failed on $anode"
    sleep 0.3
  done
  printf '%s\n' "$key" > "$MNT/tailscale.key"
  sync
  umount "$MNT" && rmdir "$MNT"
  MNT=""
  echo "Seeded tailscale.key on $anode (FAT32, label ARESKEY). The live system enrolls on first boot."
}

if [ -z "$TSKEY" ] && [ "$NONINTER" -eq 0 ]; then
  echo "Optional: paste a Tailscale auth key (tskey-...) to pre-enroll the stick, or leave blank to skip."
  ask "> " || ANS=""   # no tty => skip silently
  TSKEY="$ANS"
fi
KEY_SEEDED="skipped"
if [ -n "$TSKEY" ]; then
  seed_key "$TSKEY"
  KEY_SEEDED="yes"
fi

# ---- 7. summary ----------------------------------------------------------------
echo
echo "=================== SUMMARY ==================="
echo " artifact : $(basename "$ARTIFACT")  sha256=$(sha256sum "$ARTIFACT" | cut -d' ' -f1)"
echo " device   : $DEV (${DEV_BYTES} bytes, model ${DEV_MODEL:--})"
echo " mode     : $([ "$FULL" -eq 1 ] && echo '--full (persistence erased)' || echo 'system-region (persistence preserved/created)')"
echo " key      : tailscale.key $KEY_SEEDED"
echo "First boot:"
echo "  1) DISABLE SECURE BOOT in the firmware BEFORE anything else (the image is unsigned)."
echo "  2) Plug in the stick, open the boot menu (Lenovo/Dell F12, HP F9, ASUS F8/Esc, Acer F12, MSI F11), pick the USB entry."
echo "  3) Kiosk auto-login as 'ares'; join Wi-Fi via the tray; connect to a gateway."
echo "  Details: docs/portable-ares.md §3 (portable Ares operator guide)."
echo "==============================================="
