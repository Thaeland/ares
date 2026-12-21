# Portable Ares (USB live image + Linux container) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build two portable Ares artifacts on branch `feature/linux-usb-docker`: a bootable Debian 12 kiosk USB image and a single Linux Docker GUI image, both consuming one shared Flutter bundle build.

**Architecture:** A Docker-based bundle build (Flutter 3.44.0, exactly the release toolchain) is the single source of the app tree at `dist/bundle/`. That tree feeds a multi-stage container image (GUI via host display sockets) and a live-build chroot hook (kiosk RAW image with persistence). qemu boots the RAW image headless with a serial-console smoke service gated by a kernel cmdline flag.

**Tech Stack:** Docker 29 (build host tool), Flutter 3.44.0, Debian 12 (bookworm) live-build, systemd kiosk (lightdm + Openbox, X11), Tailscale, NetworkManager, gnome-keyring, qemu + qcow2 overlays.

**Spec:** `docs/superpowers/specs/2026-12-20-linux-usb-docker-design.md`

## Global Constraints

- Flutter **3.44.0** (framework `559ffa3f75e7402d65a8def9c28389a9b2e6fe42`, Dart 3.12.0) for every bundle build — never another version.
- Debian 12 (bookworm) is the base for both artifacts; x86_64/UEFI only.
- All builds run in Docker on this Arch host; `qemu-system-x86_64` is allowed for verification only.
- No changes to `lib/`, `linux/`, `android/`, or any app/gateway code — tooling and docs only.
- Nothing is pushed to any remote without explicit user approval. Commit author: `Thaeland <Jon.Beets@paceremail.com>`.
- The live image is unsigned; Secure Boot must be disabled on target machines (documented, not worked around).
- Windows container gateway reachability is LAN-only (documented limitation; no Tailscale sidecar).
- Release tarball pin for `Dockerfile.release`: `ares-5.5.5-linux-x86_64.tar.gz`, SHA-256 `ce7bf36c18111fc2492f2f60f9bf070854fc2a8a1981bb7d86735410190c0f4e` (35,400,173 bytes), overridable by build args.
- Bundle runtime libs (stage 2 / live image): `libgtk-3-0 libsecret-1-0 libgstreamer1.0-0 gstreamer1.0-plugins-base gstreamer1.0-plugins-good libx11-6 libunwind8 libgbm1 libdrm2 libegl1 libgles2 libegl-mesa0 libgl1-mesa-dri fontconfig fonts-liberation` (libgbm1+libdrm2 ldd-proven in Task 1; EGL/GLES/Mesa added in Task 2 — the app FATALs without GL/DRI paths).
- Bundle build apt list (stage 1): `git curl unzip xz-utils clang cmake ninja-build pkg-config libunwind-dev libgtk-3-dev libsecret-1-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev libx11-dev desktop-file-utils file ca-certificates` (ca-certificates ratified: debian:12 base has no CA bundle for the Flutter archive fetch).

## Review Focus

- **Persistence across reboot** — a marker written under `/home` and Tailscale state must survive a full power cycle of the stick; a user who configured a gateway must not be reset on reboot. (Task 6 smoke.)
- **Reflash preserves setup** — upgrading the stick by re-running `write_usb.sh` must leave the persistence partition intact; wiping saved credentials must require `--full`. (Task 7.)
- **Keyring/credential durability in the container** — saved gateway credentials must survive container removal and re-run via the named volume; losing them on every `docker rm` breaks the thin-client promise. (Task 2.)
- **Unsigned image + Secure Boot honesty** — a user on a Secure Boot machine gets a clear documented failure mode and the disable step, not a silent boot hang. (Task 8.)
- **Non-root container with writable config volume** — running with `--user $(id -u)` must not crash on first run due to unwriteable `/home` or keyring paths. (Task 2.)

---

### Task 1: Shared bundle build

**Files:**
- Create: `docker/Dockerfile.build`
- Create: `docker/build_bundle.sh`
- Create: `docker/.dockerignore` (repo-root `.dockerignore` additions if needed to keep context small)

**Interfaces:**
- Consumes: repo checkout at the current branch (Flutter 3.44.0 pin).
- Produces: `dist/bundle/` — the complete `build/linux/x64/release/bundle` tree (contains `ares` executable, `data/`, `lib/`); `dist/SHA256SUMS-bundle` — one `sha256sum` line per top-level bundle entry plus a combined tree hash line `TREE <sha256-of-sorted-file-hashes>`.

- [ ] **Step 1: Write `docker/Dockerfile.build`** — `FROM debian:12`, install the build apt list from Global Constraints, install Flutter 3.44.0 (download the official `linux-x64` archive for that version from the Flutter storage bucket, verify SHA-256 with a build arg `FLUTTER_SHA256` that must be set — no unpinned fetch), add `flutter` to PATH, `WORKDIR /src`, copy repo, run `flutter config --enable-linux-desktop && flutter pub get --enforce-lockfile && flutter build linux --release --no-pub`.

- [ ] **Step 2: Write `docker/build_bundle.sh`** — `set -euo pipefail`; builds the image (`docker build -f docker/Dockerfile.build -t ares-bundle-build:local .`), runs a throwaway container, `docker cp`s the bundle out to `dist/bundle/`, writes `dist/SHA256SUMS-bundle`, prints the bundle path. Accepts `--skip-build` to reuse the existing image.

- [ ] **Step 3: Run it and verify** — `docker/build_bundle.sh` then:
  - `test -x dist/bundle/ares`
  - `ldd dist/bundle/ares | { ! grep 'not found'; }`
  - `test -s dist/SHA256SUMS-bundle`
  Expected: all pass; bundle size in the tens of MB.

- [ ] **Step 4: Commit**

```bash
git add docker/Dockerfile.build docker/build_bundle.sh
git commit -m "docker: shared Flutter 3.44.0 bundle build for portable artifacts"
```

### Task 2: Container runtime image + Linux run wrapper

**Files:**
- Create: `docker/Dockerfile`
- Create: `docker/entrypoint.sh`
- Create: `docker/run-linux.sh`
- Create: `docker/docker-compose.linux.yml`

**Interfaces:**
- Consumes: `dist/bundle/` from Task 1 (copied into stage 2 at `/opt/ares`).
- Produces: image `ares:local`; container contract — env `DISPLAY`/`WAYLAND_DISPLAY`/`XDG_RUNTIME_DIR` passthrough, named volume `ares-config` mounted at `/home/ares/.config` and `/home/ares/.local/share/keyrings`, app user `ares` (UID via `USER_UID`/`USER_GID` build/run args, default 1000).

- [ ] **Step 1: Write `docker/Dockerfile`** — multi-stage: stage 1 = the `Dockerfile.build` build (identical content, `AS builder`); stage 2 = `debian:12-slim` + runtime libs from Global Constraints + `dbus-x11 gnome-keyring`, copy `/opt/ares` from builder, copy the desktop entry from `linux/packaging/` to `/usr/share/applications/`, install hicolor icons from the bundle, copy `entrypoint.sh`, `ENTRYPOINT ["/entrypoint.sh"]`.

- [ ] **Step 2: Write `docker/entrypoint.sh`** — as root: create/resize the `ares` user to `USER_UID`/`USER_GID`, `chown` the volume mounts, then `exec setpriv --reuid … --regid … --clear-groups` into a function that starts `dbus-daemon --session --address=unix:path=$XDG_RUNTIME_DIR/bus`, then `gnome-keyring-daemon --daemonize --unlock` with an empty password piped to it (documented posture comment at the top), then `exec /opt/ares/ares "$@"`.

- [ ] **Step 3: Write `docker/run-linux.sh`** — `docker run` with `-e DISPLAY -e WAYLAND_DISPLAY -e XDG_RUNTIME_DIR`, mounts `/tmp/.X11-unix`, the Wayland socket if set, the PipeWire/Pulse sockets under `$XDG_RUNTIME_DIR`, volume `ares-config` over both paths from the Interfaces block, `--network host` (comment: LAN gateway reach), image `ares:local`.

- [ ] **Step 4: Write `docker/docker-compose.linux.yml`** — same contract as `run-linux.sh` in compose form.

- [ ] **Step 5: Build and smoke under Xvfb** —

```bash
docker build -f docker/Dockerfile -t ares:local .
Xvfb :99 -screen 0 1280x720x24 &
DISPLAY=:99 docker run -d --name ares-smoke -e DISPLAY=$DISPLAY \
  -v /tmp/.X11-unix:/tmp/.X11-unix -v ares-config:/home/ares/.config ares:local
sleep 20; docker ps --filter name=ares-smoke --format '{{.Status}}' | grep -q Up && echo CONTAINER_UP
```

  Then prove credential durability (Review Focus): `docker exec ares-smoke sh -c 'echo marker > /home/ares/.config/persist-marker'`, `docker rm -f ares-smoke`, re-run with the same volume, `docker exec` grep the marker → must be found.

- [ ] **Step 6: Commit**

```bash
git add docker/Dockerfile docker/entrypoint.sh docker/run-linux.sh docker/docker-compose.linux.yml
git commit -m "docker: portable Ares GUI container with display/keyring plumbing"
```

### Task 3: Release-tarball container variant

**Files:**
- Create: `docker/Dockerfile.release`

**Interfaces:**
- Consumes: `entrypoint.sh` + stage-2 layout from Task 2 (reuse via a shared `docker/stage2.Dockerfile` fragment or duplication-with-comment — builder's pick, keep the contract identical).
- Produces: image `ares:release`; build args `ARES_VERSION` (default `5.5.5`), `ARES_SHA256` (default the Global Constraints pin — required, no unpinned fetch).

- [ ] **Step 1: Write `docker/Dockerfile.release`** — runtime-only stage; `ARG ARES_VERSION=5.5.5 ARES_SHA256=ce7bf36c18111fc2492f2f60f9bf070854fc2a8a1981bb7d86735410190c0f4e`; `curl` the GitHub release asset URL for `ares-${ARES_VERSION}-linux-x86_64.tar.gz`, `echo "${ARES_SHA256}  -" | sha256sum -c` on the stream, extract to `/opt/ares`, then the same stage-2 steps as Task 2.

- [ ] **Step 2: Build and smoke** — `docker build -f docker/Dockerfile.release -t ares:release .` then repeat the Xvfb launch check from Task 2 step 5 against `ares:release`. Expected: `CONTAINER_UP`.

- [ ] **Step 3: Commit**

```bash
git add docker/Dockerfile.release
git commit -m "docker: release-tarball container variant pinned to published SHA-256"
```

### Task 4: live-build kiosk config

**Files:**
- Create: `usb/live-build/auto/config`
- Create: `usb/live-build/config/archives/tailscale.list.chroot` + `tailscale.key.chroot`
- Create: `usb/live-build/config/package-listes/live.list.chroot`
- Create: `usb/live-build/config/includes.chroot/etc/lightdm/lightdm.conf` (autologin session `ares-kiosk`)
- Create: `usb/live-build/config/includes.chroot/etc/xdg/openbox/autostart` (launch `/opt/ares/ares`, `nm-applet`, keyring)
- Create: `usb/live-build/config/includes.chroot/etc/xdg/openbox/environment` (keyring/dbus env)
- Create: `usb/live-build/config/includes.chroot/usr/share/xsessions/ares-kiosk.desktop`
- Create: `usb/live-build/config/includes.chroot/etc/systemd/system/ares-smoke.service` (masked by default; runs only when kernel cmdline has `ares.smoke=1`; see Task 6)
- Create: `usb/live-build/config/includes.chroot/etc/systemd/system/ares-tailscale-key.service` (oneshot: on first boot, if a `tailscale.key` file exists on the writable FAT partition, run `tailscale up --authkey=$(cat …)` once, then stamp `/var/lib/ares-live/tailscale-done` so it never re-runs)
- Create: `usb/live-build/config/hooks/00-inject-bundle.chroot` (copies `/inject/bundle` → `/opt/ares`, installs desktop entry + icons)
- Create: `usb/live-build/config/persistence.conf` (`/ union`)

**Interfaces:**
- Consumes: `dist/bundle/` mounted at `/inject/bundle` inside the build container (Task 5).
- Produces: a working `lb build` config tree; RAW image contract: boot → lightdm autologin → Openbox session → fullscreen Ares; persistence partition label `persistence` covering `/home` (hence Ares config `~/.config/com.hermesagent.ares`, keyrings) plus `/etc/NetworkManager` and `/var/lib/tailscale` (list them in `persistence.conf` alongside `/home`).

- [ ] **Step 1: Write `auto/config`** — `lb config --architecture amd64 --distribution bookworm --binary-images hdd --bootappend-live "boot=live components quiet persistence ares.autologin=1" --archive-areas "main contrib non-free-firmware"`; mirror defaults; X11 kiosk rationale comment (X11 chosen because the app's global hotkey is X11-only and X11 is the qualified path). NOTE (live-build 20230502 reality, verified in Task 4): `--persistence`, `--persistence-label`, `--username`, and `--firmware` flags do NOT exist in this version — persistence is enabled by the `persistence` bootarg in `bootappend-live` (default label is `persistence`, driven by `persistence.conf`); the kiosk user is created by a `config/hooks/90-kiosk-user.chroot` hook; firmware arrives via `--archive-areas`. `auto/config` must forward `"$@"` to `lb config` so callers can append bootargs (later duplicates win).

- [ ] **Step 2: Write package lists** — `live.list.chroot`: `live-boot systemd lightdm openbox xterm x11-xserver-utils xdotool scrot nm-applet network-manager-gnome gnome-keyring libpam-gnome-keyring fonts-liberation xdg-utils tailscale firmware-misc-nonfree firmware-iwlwifi firmware-amd-graphics`; plus the Task 2 runtime libs (they arrive with the bundle's deps — list explicitly anyway).

- [ ] **Step 3: Write the Tailscale archive files** — `tailscale.list.chroot` pointing at `https://pkgs.tailscale.com/stable/debian bookworm main` + the pinned signing key in `tailscale.key.chroot` (fetch the current key from pkgs.tailscale.com at config-authoring time and store it in-repo).

- [ ] **Step 4: Write the kiosk session includes** — lightdm autologin user `ares`; xsessions entry; Openbox autostart: `gnome-keyring-daemon --start --components=secrets` (empty-login auto-unlock via `libpam-gnome-keyring`), `nm-applet`, then `/opt/ares/ares`; `nm-applet` gives the kiosk a Wi-Fi joiner.

- [ ] **Step 5: Write `ares-smoke.service`** — `ConditionKernelCommandLine=ares.smoke=1`; on start: wait for `DISPLAY=:0`, find the Ares window by `xdotool search --class com.hermesagent.ares` (fallback `--name Ares`), print `SMOKE_OK window=<id>` or `SMOKE_FAIL` to console; then if `/home/ares/smoke-marker` absent write it and print `PERSIST_WRITE`, else print `PERSIST_READ`. Do NOT use `xdotool search --name .` as a fallback — it matches any titled window (e.g. trayer) and false-passes when Ares is dead. XAUTHORITY discovery must run INSIDE the retry loop (the unit can fire before the autologin session spawns openbox, so a one-shot discovery races and false-fails).

- [ ] **Step 6: Write the bundle injection hook + persistence.conf** — hook copies `/inject/bundle/*` to `/opt/ares`, chmods `ares` +x, installs `linux/packaging/com.hermesagent.ares.desktop` and hicolor icons; `persistence.conf` lines: `/home union`, `/etc/NetworkManager union`, `/var/lib/tailscale union`.

- [ ] **Step 7: Verify config lint only** (full build is Task 5) — `bash -n` every script/hook; `xmllint`/`desktop-file-validate` the xsessions/desktop entries if available locally via a throwaway `debian:12` container.

- [ ] **Step 8: Commit**

```bash
git add usb/live-build
git commit -m "usb: Debian 12 live-build kiosk config with persistence and tailscale"
```

### Task 5: Image build orchestration

**Files:**
- Create: `usb/build_image.sh`

**Interfaces:**
- Consumes: `usb/live-build/` (Task 4), `dist/bundle/` (Task 1, or `--bundle <dir>`).
- Produces: `dist/ares-live-<version>.img` (RAW, dd-able), `dist/ares-live-<version>.iso` (hybrid, Ventoy-friendly), `dist/SHA256SUMS-live`. `<version>` read from `pubspec.yaml` exactly like `release.yml` does.

- [ ] **Step 1: Write `usb/build_image.sh`** — `set -euo pipefail`; resolves bundle (default `dist/bundle/`, error if absent unless `--bundle`); runs `debian:12` container with `--privileged -v "$PWD:/work"`, installs `live-build` inside, runs `lb build` in `/work/usb/live-build` with `/inject/bundle` bind-mounted from the resolved bundle; copies `live-image-amd64.hybrid.iso` → `.iso` and the RAW hdd image → `.img`; writes `dist/SHA256SUMS-live`. A `--smoke` flag appends `ares.smoke=1` to the live-boot kernel cmdline (via `LB_BOOTAPPEND_LIVE`), producing the smoke-flavored image Task 6 requires.

- [ ] **Step 2: Run the full build** — `usb/build_image.sh` (expect a long run; run with background+notify). Expected: both artifacts exist, `file dist/ares-live-*.img` reports `DOS/MBR boot sector` or `x86 boot sector`, `test -s dist/SHA256SUMS-live`. With `--smoke`, artifact names gain the suffix (`ares-live-<version>-smoke.img/.iso`) so Task 6 can tell flavors apart.

- [ ] **Step 3: Commit**

```bash
git add usb/build_image.sh
git commit -m "usb: live-build orchestration emitting RAW+ISO with checksums"
```

### Task 6: qemu boot smoke + persistence proof

**Files:**
- Create: `usb/qemu_smoke.sh`

**Interfaces:**
- Consumes: `dist/ares-live-*.img` (Task 5), `ares-smoke.service` cmdline contract (Task 4).
- Produces: exit 0 + console log at `dist/qemu-smoke.log` containing `SMOKE_OK` and, on second boot, `PERSIST_READ`.

- [ ] **Step 1: Write `usb/qemu_smoke.sh`** — requires a smoke-flavored image (`build_image.sh --smoke`, which puts `ares.smoke=1` on the live-boot cmdline; the script errors with that hint if the image name lacks the `-smoke` suffix). Converts the RAW image to a qcow2 base (`qemu-img convert`), then boots it **twice** against the same disposable qcow2 overlay (never `-snapshot` — persistence must be real), UEFI via OVMF (`-bios` pointing at the host's `edk2-x86_64-code`/`ovmf_x64.bin`), `-display none -serial file:dist/qemu-smoke.log`. Boot 1: wait for `SMOKE_OK` then `PERSIST_WRITE` in the log (the smoke service powers off after printing). Boot 2: wait for `PERSIST_READ`. On all three markers print `QEMU_SMOKE_PASS`, else dump the log tail and exit 1.

- [ ] **Step 2: Run it** — `usb/build_image.sh --smoke && usb/qemu_smoke.sh`. Expected: `QEMU_SMOKE_PASS`, log saved to `dist/qemu-smoke.log`.

- [ ] **Step 3: Commit**

```bash
git add usb/qemu_smoke.sh usb/build_image.sh
git commit -m "usb: qemu boot smoke with two-boot persistence proof"
```

### Task 7: Guarded USB writer with persistence preservation

**Files:**
- Create: `usb/write_usb.sh`
- Create: `usb/test_write_usb.sh`

**Interfaces:**
- Consumes: `dist/ares-live-*.img`.
- Produces: `write_usb.sh [--full] [--dry-run] <device>` — refuses non-removable targets; default mode writes only the system partition region of the image (everything before the persistence partition start, determined from the image's own GPT/MBR via `fdisk -l` on the image file) and leaves the stick's persistence partition untouched; `--full` dd's the whole image.

- [ ] **Step 1: Write the failing test `usb/test_write_usb.sh`** — on a loop-backed 4 GB file: (a) `--dry-run` prints the planned `dd` command and writes nothing (verify by hash); (b) targeting a non-removable loop device without `--force-removable-check-override` is refused with exit 2; (c) after a simulated system-partition write, a marker file created in the loop's persistence partition region still reads back. Exit 0 = pass.

- [ ] **Step 2: Run the test to verify it fails** — `bash usb/test_write_usb.sh` → FAIL (script missing).

- [ ] **Step 3: Implement `write_usb.sh`** — guards: target must exist, be a block device, pass `udevadm info -q property -n "$dev" | grep ID_DRIVE_MEDIA_FLASH=1` or `rm` removable check; print target + size, require typing the device name; compute system-region size from the image partition table (last system partition end sector; if the image has no persistence partition, system region = whole image and warn that persistence will be lost); `dd bs=4M status=progress` of that prefix; `--full` = whole image.

- [ ] **Step 4: Run the test to verify it passes** — `bash usb/test_write_usb.sh` → PASS.

- [ ] **Step 5: Commit**

```bash
git add usb/write_usb.sh usb/test_write_usb.sh
git commit -m "usb: guarded writer preserving persistence partition on reflash"
```

### Task 8: Operator guide + Windows wrapper

**Files:**
- Create: `docs/portable-ares.md`
- Create: `docker/run-windows.ps1`
- Create: `docker/docker-compose.windows.yml`

**Interfaces:**
- Consumes: everything above (exact commands must match the shipped scripts).
- Produces: the operator contract — first-boot steps, run commands, limitations.

- [ ] **Step 1: Write `docker/run-windows.ps1` + `docker/docker-compose.windows.yml`** — no socket mounts (Docker Desktop ≥4.11 auto-forwards WSLg display/audio); named volume for config; comment block stating the LAN-only gateway limitation with the reason (Windows Tailscale doesn't route into containers).

- [ ] **Step 2: Write `docs/portable-ares.md`** — sections: build (bundle → container → USB), write the USB (`write_usb.sh`, Ventoy note), **Secure Boot disable step first** in first-boot instructions, first-run gateway connect (LAN + Tailscale IP/MagicDNS + `tailscale.key` pre-seed), container usage Linux/Windows (one-liners from the wrappers), persistence & security posture (what lives where, keyring empty-password tradeoff, volume permissions), troubleshooting (no tray host, Wayland hotkey disabled row, Secret Service errors, Secure Boot symptom), real-hardware checklist (UEFI boot menu per-vendor, Wi-Fi join, tailnet connect, reflash upgrade).

- [ ] **Step 3: Verify command accuracy** — grep every command in the doc against the actual scripts (flags, paths, image tags); fix drift.

- [ ] **Step 4: Commit**

```bash
git add docs/portable-ares.md docker/run-windows.ps1 docker/docker-compose.windows.yml
git commit -m "docs: portable Ares operator guide and Windows run wrapper"
```
