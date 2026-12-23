# Portable Ares — operator guide

Two ways to run Ares without installing it on a machine:

1. **Bootable USB** — boot a PC from the stick; it comes straight into a
   full-screen Ares kiosk (Debian 12 live system), leaving the internal
   disk untouched. Gateway connections, Wi-Fi profiles and Tailscale state
   persist on the stick.
2. **Container** — `docker run` the Ares GUI on any machine with Docker:
   Linux hosts directly, Windows hosts via Docker Desktop/WSLg.

Both run the same Linux bundle the official release ships.

> **Verification honesty:** everything below was written and grep-verified
> against the shipped scripts on the Linux build host. The Windows wrapper
> (`docker/run-windows.ps1`, `docker/docker-compose.windows.yml`) has
> **not been executed on Windows** — the build host has no PowerShell; it
> is a static mirror of `docker/run-linux.sh`'s contract.

---

## 0. Quick install from another computer (one command)

You do not need this repo to make a stick. From any Linux machine — or from
Windows via WSL2 — one command downloads the release image, verifies its
sha256, helps you pick the USB stick safely, writes it with the guarded
writer, and can pre-seed a Tailscale auth key.

**Linux (or inside a WSL2 distro):**

```bash
curl -fsSL https://github.com/Thaeland/ares/releases/download/usb-live-5.5.7/install-ares-usb.sh | bash
```

**Windows (PowerShell; relays into WSL2, which must already have a distro —
`wsl --install` if not):**

```powershell
iex (iwr -useb https://github.com/Thaeland/ares/releases/download/usb-live-5.5.7/install-ares-usb.ps1)
```

What it asks you:

1. **Flavor** — "Is the target PC UEFI-only? [y/N]". The raw `.img` boots
   BIOS/legacy (MBR) only; the `.iso` is hybrid and boots UEFI *and* BIOS.
   (The release ships the image gzipped as `ares-live-5.5.7.img.gz` because
   of GitHub's 2 GiB asset cap; the installer gunzips and checksums the
   decompressed file for you.)
2. **Target disk** — a numbered table of candidate disks (never loop devices,
   never a disk with mounted partitions, never the disk containing `/`).
   You then type the exact device path to confirm.
3. **Tailscale key (optional)** — paste a `tskey-...` auth key or leave blank.
   If given, a 16 MiB FAT32 partition labeled `ARESKEY` is created holding
   `tailscale.key`, and the stick auto-enrolls on first boot.

Non-interactive automation: `--device /dev/sdX --flavor iso --yes` (plus
`--file`, `--url`, `--release`, `--tailscale-key`, `--full`, `--dry-run`,
`--list-disks`; see `--help`). `--yes` skips the typed-path confirmation and
is for automation only.

Inside WSL2 there is no udev database, so the writer's removable-media guard
cannot see USB evidence; the installer passes
`--force-removable-check-override` to `write_usb.sh` only in that case and
prints why — safety then rests on the mounted-disk/root-disk exclusions plus
the typed-path confirmation.

Manual build-and-write flow (this repo, no installer): §1 and §2 below.

---

## 1. Build

All builds happen in this repo checkout and need only Docker on the host.
Artifacts land in `dist/` (gitignored). The current bundle version is
**5.5.7** (read from `pubspec.yaml`), so artifacts are named
`ares-live-5.5.7.img` / `.iso` unless you change the version.

### 1.1 Build the shared bundle (prerequisite for the USB image)

```bash
docker/build_bundle.sh            # add --skip-build to reuse the build image
```

Produces `dist/bundle/` (the Flutter linux bundle) and
`dist/SHA256SUMS-bundle`. Flutter is pinned to 3.44.0 (SHA-pinned; override
via `FLUTTER_VERSION`/`FLUTTER_SHA256` env only together).

### 1.2 Build the container image

Either variant needs the shared runtime base first:

```bash
docker build -f docker/Dockerfile.runtime-base -t ares-runtime-base:local .
```

- **From this checkout's source** (Flutter build, image tag `ares:local`):

  ```bash
  docker build -f docker/Dockerfile -t ares:local .
  ```

- **From the published GitHub release tarball** (image tag `ares:release`):

  ```bash
  docker build -f docker/Dockerfile.release -t ares:release .
  ```

  `Dockerfile.release` defaults to **v5.5.5** (`ARG ARES_VERSION=5.5.5`
  with its pinned `ARES_SHA256`) because v5.5.7 was still a draft release
  when the pin was set. To build a different version, pass **both** args:

  ```bash
  docker build -f docker/Dockerfile.release \
    --build-arg ARES_VERSION=<ver> --build-arg ARES_SHA256=<sha256-of-tarball> \
    -t ares:release .
  ```

### 1.3 Build the USB image

```bash
usb/build_image.sh                    # normal flavor
usb/build_image.sh --smoke            # smoke flavor (dev, see §7)
usb/build_image.sh --bundle <dir>     # bundle dir other than dist/bundle
```

Runs Debian live-build inside a privileged Debian 12 Docker container
(the app is never compiled here — the bundle from §1.1 is injected).
Environment knobs:

- `PERSIST_SIZE_GB` — size to grow the RAW image by for the persistence
  partition (default `2`).
- `LB_KEEP=1` — keep the existing build dir to resume (default wipes).

Outputs in `dist/`:

| Artifact | Boot modes | Notes |
|---|---|---|
| `ares-live-<version>.img` | **BIOS/MBR only** (CSM/legacy) | live-build 20230502 hdd images carry syslinux and no ESP; dd-able; includes a baked-in 2 GiB `persistence` partition |
| `ares-live-<version>.iso` | **hybrid: UEFI (grub-efi) + BIOS (isolinux)** | dd it or drop it on Ventoy for UEFI-only machines |
| `SHA256SUMS-live` | — | covers all `ares-live-*` artifacts |

Verify checksums before writing (`SHA256SUMS-live` uses paths relative to
`dist/`):

```bash
cd dist && sha256sum -c SHA256SUMS-live
```

**Boot-mode reality, stated plainly:** the RAW `.img` will *not* boot on a
UEFI-only machine (no CSM). On modern UEFI firmware either dd the `.iso`
instead, or put the `.iso` on a Ventoy stick. Persistence works with either
boot path as long as a `persistence`-labeled partition exists somewhere on
the stick (live-boot scans all disks) — see §2.

---

## 2. Write the USB

> If you just want a stick from another computer without this repo, use the
> one-command installer in §0 — it wraps this writer.

Use the guarded writer (self-elevates via `sudo`; `--dry-run` does not):

```bash
usb/write_usb.sh --dry-run /dev/sdX     # print the plan, write nothing
usb/write_usb.sh /dev/sdX               # normal write (default image: newest
                                        # non-smoke dist/ares-live-*.img)
usb/write_usb.sh --image dist/ares-live-5.5.7.img /dev/sdX
usb/write_usb.sh --full /dev/sdX        # whole-stick write (fresh start)
```

Behaviour and guards:

- **Default (system-region) mode** writes only the image bytes up to the end
  of the last non-persistence partition, so an existing `persistence`
  partition on the stick **survives a reflash** — upgrading Ares does not
  wipe gateway credentials, Wi-Fi profiles or Tailscale state.
- **First write to a blank stick**: a `persistence` partition is created in
  the remaining space (`mkfs.ext4 -L persistence`) and seeded with
  `/persistence.conf` **at the partition root** (live-boot reads it there —
  `/conf/persistence.conf` is inert). Needs ≥128 MiB free beyond the system
  region.
- **`--full`** writes the entire image including its own persistence
  partition — this *erases* persistence. Refuses targets smaller than the
  image.
- The writer refuses anything that is not an existing, unmounted, removable
  block device (exit 2), and requires you to type the device path to
  confirm. `--force-removable-check-override` exists **only** for
  loop-device tests — it disables the removable-media guard and must never
  be used to point this tool at a real internal disk.

**Ventoy note:** for UEFI-only machines, copy `ares-live-<version>.iso`
onto a Ventoy stick instead of dd'ing. Ventoy sticks have no persistence
partition, so either boot without persistence or add one manually to the
Ventoy stick: create a partition, `mkfs.ext4 -L persistence /dev/sdXN`,
mount it, and write `/persistence.conf` **at the partition root** with:

```
/home union
/etc/NetworkManager union
/var/lib/tailscale union
```

---

## 3. First boot on a machine

**Step 0 — disable Secure Boot in the firmware, BEFORE anything else.**
The live image is unsigned (no shim/MOK signing — deliberate design
choice). With Secure Boot on, the firmware refuses the bootloader: typical
symptoms are "Invalid signature detected. Check Secure Boot Policy" or the
stick simply not appearing/booting ("No bootable device"). There is no
workaround other than turning Secure Boot off (re-enable it after removing
the stick if you like).

Then:

1. Plug the stick in, power on, open the boot menu (see §8 for per-vendor
   keys), pick the USB entry (on UEFI-only machines pick the `.iso`-based
   stick — the `.img` needs a "legacy"/CSM entry).
2. The kiosk auto-logs in user `ares` and launches full-screen Ares. No
   password is asked. (Console fallback login exists — see §6, password
   `live`.)
3. **Wi-Fi** (if needed): the tray (top-right, trayer) hosts the nm-applet —
   pick your network there. Ethernet comes up via DHCP automatically.
4. **Connect to a gateway** in the Ares first-run wizard. The gateway URL
   can be:
   - a LAN address (`http://192.168.x.x:port`), or
   - a **Tailscale IP / MagicDNS name** — but the tailnet must be enrolled
     first, and the kiosk image ships **no sudo and a locked root
     account**, so the supported enrollment path is the `tailscale.key`
     pre-seed below (there is no interactive `tailscale up` on the stick).
5. Everything you save (gateway connections, Wi-Fi, tailnet state) lands on
   the stick's persistence partition (§6).

**Headless-ish pre-seed (`tailscale.key`):** to enroll the stick on your
tailnet without typing anything at the kiosk, drop a one-line file named
`tailscale.key` (your `tskey-...` auth key) at the root of any FAT
partition on the stick (e.g. the ESP of the dd'ed ISO, or a small FAT
partition you add). On boot, `ares-tailscale-key.service` mounts FAT
partitions read-only, runs
`tailscale up --authkey=<key> --hostname ares-live`, and stamps
`/var/lib/ares-live/tailscale-done` on success so it never re-runs; a
failed attempt retries next boot. Check `journalctl -u
ares-tailscale-key.service` if it seems ignored.

---

## 4. Run the container — Linux host

One-liner (image from §1.2):

```bash
docker/run-linux.sh
```

Env overrides: `ARES_IMAGE=ares:release docker/run-linux.sh` (run the
release-tarball image), `ARES_CONTAINER_NAME`, `ARES_CONFIG_VOLUME`,
`ARES_KEYRING_VOLUME`, `ARES_DETACH=1` (detached). Extra args pass through
to `/opt/ares/ares`. Compose form:

```bash
docker compose -f docker/docker-compose.linux.yml up
```

The wrapper mounts the X11 socket, the Wayland socket when set, and
PipeWire/Pulse sockets when present, uses `--network host` (so LAN
gateways are reachable), and runs the app non-root via the entrypoint's
`USER_UID`/`USER_GID` drop — do not add `docker --user`.

## 5. Run the container — Windows host

Prerequisite: **Docker Desktop ≥ 4.11** (WSL2 backend). WSLg auto-forwards
display and audio into Linux containers, so the Windows wrapper has **no
socket mounts at all** — unlike the Linux one.

One-liner (from the repo root in PowerShell):

```powershell
.\docker\run-windows.ps1
```

or the compose form:

```powershell
docker compose -f docker/docker-compose.windows.yml up
```

Same env overrides as Linux (`$env:ARES_IMAGE`, `$env:ARES_DETACH=1`, …).
`USER_UID`/`USER_GID` are not needed on WSLg (Windows UIDs are meaningless
to the container; the entrypoint defaults to 1000:1000 and fixes volume
ownership itself).

**Limitation — LAN-only gateways on Windows.** The Tailscale client on
Windows does not route traffic into Docker containers (Docker Desktop's
NAT'd WSL2 backend has no route into the tailnet, and there is no
Linux-style host networking), and no Tailscale sidecar is added. A gateway
reachable only over the tailnet will **not** be reachable from the Windows
container. Use a LAN-reachable gateway, or use the USB live image for
tailnet-only gateways.

> Not executed on Windows: the build host has no PowerShell. The wrapper
> and compose file are static mirrors of the Linux contract.

---

## 6. Persistence & security posture

### What lives where

**USB stick** — one ext4 partition labeled `persistence`, selected by
`/persistence.conf` at its **root** (not `/conf/` — live-boot ignores
that path):

| Union path | What it preserves |
|---|---|
| `/home` | Ares settings + gateway connections (`~/.config/com.hermesagent.ares`), keyring (`~/.local/share/keyrings`) |
| `/etc/NetworkManager` | saved Wi-Fi profiles |
| `/var/lib/tailscale` | tailnet node keys / state |

The `.img` bakes this partition in (default 2 GiB, `PERSIST_SIZE_GB`
override); `write_usb.sh` creates it on first write to a blank stick and
preserves it on reflash (system-region dd). `--full` erases it.

**Container** — two named volumes (never aliased onto each other):
`ares-config` → `/home/ares/.config`, `ares-keyrings` →
`/home/ares/.local/share/keyrings`. Credentials survive `docker rm` +
re-run on the same volumes.

### Security posture — read this

- **The live user `ares` has password `live`** (Debian live-image
  convention). The kiosk auto-logs in without a password, and anyone with
  physical access can reach a shell (e.g. console VT) as `ares` with
  `live` — and `sudo` is not installed, but the persistence partition is
  readable from any Linux box. **A booted stick is a tailscale-enrolled
  machine on your tailnet with your saved gateway credentials.** Treat the
  physical stick as a secret: don't leave it plugged into machines you
  don't control, and use `write_usb.sh --full` (or wipe the persistence
  partition) before disposing of one.
- **The keyring auto-unlocks with an empty password** — on the live image
  (PAM + session autostart) and in the container (entrypoint seeds
  `login.keyring` from a template and unlocks it headlessly). This is what
  lets libsecret work unattended, at the cost that stored gateway secrets
  are protected at rest **only by file/volume permissions**, not by a
  passphrase. Same tradeoff both places; do not treat the keyring as
  secret-at-rest protection.
- Container volume permissions: the entrypoint chowns the volumes to
  `USER_UID:USER_GID` and runs the app unprivileged via `setpriv`; the
  seeded keyring file is world-readable *inside the container* (0644),
  which the empty-password posture already implies.
- The live system never touches, mounts or modifies the host machine's
  internal disk.

---

## 7. Development verification tools (not operator flow)

- `usb/build_image.sh --smoke` builds a `-smoke.img`/`-smoke.iso` flavor
  with `ares.smoke=1 console=ttyS0,115200` bootargs; `ares-smoke.service`
  prints `SMOKE_OK` / `PERSIST_WRITE` / `PERSIST_READ` markers.
- `usb/qemu_smoke.sh [path/to/ares-live-<ver>-smoke.img]` boots the smoke
  image in qemu twice against one overlay and proves boot + app window +
  persistence survival (`QEMU_SMOKE_PASS`). Dev tool: needs
  `qemu-system-x86_64`, `qemu-img`, `python3` on the host; the RAW image
  is booted via SeaBIOS (it is BIOS/MBR-only).
- `usb/verify_image.sh [normal|smoke]` — artifact checks (partition table,
  persistence.conf at partition root, bootargs, squashfs contents) inside
  a privileged debian:12 container.
- `usb/test_write_usb.sh` — loop-device test suite for `write_usb.sh`.

---

## 8. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| Stick won't boot; "Invalid signature detected. Check Secure Boot Policy" or firmware won't pick the stick | **Secure Boot is enabled.** Disable it in firmware (§3 step 0). The image is unsigned by design. |
| `.img` stick absent from UEFI boot menu / boots to "no bootable device" on a UEFI-only machine | The RAW `.img` is BIOS/MBR-only. Enable CSM/legacy boot, or use the `.iso` (hybrid UEFI+BIOS) — dd it or use Ventoy. |
| Nothing survives a reboot on the stick | Persistence not active: the partition must be labeled `persistence`, carry `/persistence.conf` **at its root**, and the bootargs must include `persistence` (they do on these images). Check `grep upperdir /proc/mounts` — you want `upperdir=/run/live/persistence/...`. |
| Global summon hotkey does nothing (container on a Wayland host) | The app's global hotkey is **X11-only** — on a Wayland session it is disabled (the live kiosk is X11/Openbox by design for exactly this reason). Run the container under an X11 session, or use the live USB. |
| No tray icon in the container | Expected: the container has no tray/notification host. Wi-Fi joining via tray (trayer + nm-applet) is a live-stick feature only. |
| Secret Service errors ("Cannot assign requested address", "Object does not exist at path …/collection/login") | The `login` keyring collection is missing or the bus is wrong. The entrypoint (container) and openbox autostart (live) seed and unlock it automatically; if a container volume predates the seeding, recreate it: `docker volume rm ares-keyrings` (any credentials saved before seeding are unusable anyway). |
| `tailscale.key` seems ignored | One-line key at the root of a FAT partition; runs once and stamps `/var/lib/ares-live/tailscale-done` on success. Inspect `journalctl -u ares-tailscale-key.service`. |
| Windows container can't reach a tailnet-only gateway | By design (§5): LAN-only on Windows. Use a LAN gateway or the USB image. |
| `write_usb.sh` says `REFUSED: … not removable USB media` | The guard thinks `/dev/sdX` is an internal disk. Replug, check the path with `lsblk`, and never use `--force-removable-check-override` on a real disk. |

---

## 9. Real-hardware checklist (first field use)

1. **Enter the boot menu** at power-on (vendor-dependent): Lenovo **F12**
   (or the pinhole Novo button), Dell **F12**, HP **F9**, ASUS **F8** or
   **Esc**, Acer **F12**, MSI **F11**, Samsung **F12**, Microsoft Surface
   (hold Volume Down while powering on). If unsure, check the vendor docs.
2. **Secure Boot: disabled** (§3 step 0).
3. Boot the stick (`.iso`/Ventoy for UEFI-only firmware; `.img` needs a
   legacy/CSM entry).
4. Kiosk comes up → join Wi-Fi via the tray nm-applet (or plug in
   Ethernet).
5. Connect to a gateway: LAN URL, or enroll the tailnet via the
   `tailscale.key` pre-seed (§3) and use the Tailscale IP / MagicDNS name.
6. **Prove persistence:** create a file in `/home/ares`, reboot the machine,
   confirm the file and your gateway connection are still there.
7. **Upgrade path:** build a new image, then
   `usb/write_usb.sh /dev/sdX` (system-region mode) — your persistence
   partition is preserved automatically. Use `--full` only for a deliberate
   fresh start.
