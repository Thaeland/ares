# Portable Ares: bootable USB live image + single Linux container

Date: 2026-12-20
Branch: `feature/linux-usb-docker` (fork `Thaeland/ares`), cut from tag `v5.5.7`
Owner decisions: boot-from-USB (not plug-and-run stick app); development on the fork; one Linux container image serving both Linux and Windows hosts.

## Intent and why

Jon wants Ares usable on machines he doesn't control, without installing anything on them:

1. **Bootable USB**: boot a PC from the stick and the machine comes up straight into Ares, leaving the internal disk untouched. Because Ares is a thin client, the live system must bring up its own networking and keep gateway connections and credentials across reboots.
2. **Container**: `docker run` brings up the Ares GUI on any machine with Docker — Linux hosts directly, Windows hosts via Docker Desktop/WSLg — with no native install.

Both consume the same Linux bundle the official release ships, so behavior matches the released app.

## Goals

- A RAW USB image (`dd`-able to a stick) that boots x86_64 UEFI machines into a full-screen Ares kiosk session, with:
  - automatic networking (Ethernet DHCP by default, Wi-Fi via NetworkManager UI),
  - Tailscale available so the stick can reach a gateway over the tailnet from anywhere,
  - a persistence area on the stick so Ares settings, gateway connections, Tailscale state and saved credentials survive reboot.
- A single Linux Docker image that runs the Ares GUI, rendering to the host display and audio, with a named volume for settings/credentials. Same image on Linux (X11/Wayland socket mounts) and Windows (WSLg).
- Reproducible build: both artifacts build from this branch on Jon's Arch box using Docker; no host toolchain beyond Docker required.
- Written operator docs: how to write the USB, first boot, connect to a gateway, run the container on Linux and on Windows.

## Non-goals

- No ARM/aarch64 USB image (x86_64 UEFI only; the release Linux assets are x86_64).
- No legacy BIOS boot (UEFI only; can be added later).
- No true Windows container (a Windows-base container cannot host a Flutter Linux GUI; WSLg covers Windows).
- No distro packages (deb/flatpak/AUR), no installer changes, no changes to the app's Dart code or the gateway.
- No Secure Boot support: the live image is unsigned and Secure Boot must be disabled in firmware on target machines (documented first-boot step). Shim/MOK signing is out of scope.
- No tailnet access from the Windows container: on Windows the container reaches LAN-reachable gateways only (documented limitation; no Tailscale sidecar).
- No unattended first-boot gateway enrollment: a human enters the gateway URL/credentials once on the kiosk (or passes a Tailscale auth key at boot).

## Anti-goals

- The USB must not touch, mount or boot-modify the machine's internal disk.
- No weakening of the app's security model to make kiosk/container life easier (no auto-unlocked plaintext credential stores beyond what the live OS's own keyring policy already is, and that policy is stated explicitly below).
- No divergence of the shipped app: both artifacts run the same bundle the release ships; no fork-only app patches on this branch.

## Constraints

- Development lives on the fork (`Thaeland/ares`, SSH remote already configured). Nothing is pushed without explicit approval (standing policy).
- Build host: Arch Linux (CachyOS), Docker 29 + podman 6 available, no native Flutter/GTK toolchain assumed. `qemu-system-x86_64` is installed on this host and is an accepted exception to the Docker-only rule, used solely for image verification (`usb/qemu_smoke.sh`); all *builds* stay Docker-only.
- The Linux bundle must be built with Flutter **3.44.0** — the pin used by `release.yml`'s linux job on this branch's tag and by `docs/linux-runner.md` (framework `559ffa3f75e7402d65a8def9c28389a9b2e6fe42`, Dart 3.12.0). The bundle build is the single source of the bundle for both artifacts, so everything matches the released app and its qualification evidence.
- Debian 12 (bookworm) is the qualification distro for the Linux runner (see `docs/linux-runner.md`); both artifacts are Debian 12 based to reuse that evidence.
- Runtime library needs of the bundle: GTK3, GStreamer + base/good plugins, libsecret, libX11 (per `docs/linux-runner.md` and the release workflow's apt list).
- Credentials on Linux go through the session Secret Service (libsecret); a live/kiosk system needs a keyring daemon (gnome-keyring) with an auto-unlock policy, and the persistence implications are documented, not hidden.

## Approaches considered

### USB live image

1. **Debian 12 live-build (chosen).** The release's own qualification distro; GTK/GStreamer dependency story already proven there; live-build gives a hybrid ISO/RAW image with a built-in persistence mechanism; `tailscale` packages cleanly. Cost: ~1.5–2 GB image.
2. Buildroot minimal. Smallest image (~200 MB), fully reproducible, but every piece of the GTK/GStreamer/Flutter runtime stack is hand-assembled and re-qualified. Rejected: weeks of effort for a size win nobody asked for.
3. Arch archiso profile. Natural on this host, but re-qualifies the app on a distro with zero existing Linux evidence. Rejected for the same reason as (2), weaker.

### Container

One sensible shape (chosen): multi-stage Dockerfile — stage 1 is the CI-pinned Flutter toolchain building `flutter build linux --release` from this repo (same apt package list the release workflow's linux job uses); stage 2 is a slim Debian 12 runtime with the bundle. A second, runtime-only Dockerfile consumes the official release tarball instead of building, for users who just want to run the published app.

Rejected: a build-only container (doesn't match what Jon asked for), and a Windows-base container (cannot host a Flutter Linux GUI).

## Design

### Shared bundle build (`docker/`)

- `docker/Dockerfile.build` — `debian:12` + Flutter 3.44.0 + the release workflow's apt list; runs `flutter pub get --enforce-lockfile && flutter build linux --release --no-pub`; outputs the `build/linux/x64/release/bundle` tree. This is the single source of the Ares bundle for both artifacts.
- `docker/build_bundle.sh` — builds the image, runs a throwaway container, copies the bundle out to `dist/bundle/`, records `SHA256SUMS`.

### Container image (`docker/`)

- `docker/Dockerfile` — stage 1 = `Dockerfile.build` content; stage 2 = `debian:12-slim` + runtime libs (gtk-3, gstreamer1.0 + base/good, libsecret, libx11, hicolor icon theme, fonts) + the bundle at `/opt/ares` + desktop entry + entrypoint script.
- `docker/Dockerfile.release` — stage 2 only, downloading `ares-<ver>-linux-x86_64.tar.gz` from the GitHub release with a pinned SHA-256 build arg (defaults documented; never an unpinned fetch). Default target is the latest **published** release (v5.5.5): v5.5.7 carries the same assets but is still a draft, and draft assets need authenticated download — the version and SHA are build args so v5.5.7 works once published.
- Entrypoint (`docker/entrypoint.sh`):
  - accepts `DISPLAY`, `WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR` passthroughs; mounts are supplied by the run scripts, not the image;
  - starts a session D-Bus and `gnome-keyring-daemon --daemonize --unlock` with an empty login password so libsecret works headlessly (documented security posture: container credentials are protected at rest only by the volume's file permissions);
  - drops to a non-root app user (UID overridable to match the host user via `--user` or `USER_UID`/`USER_GID` env);
  - execs `/opt/ares/ares`.
- Run wrappers:
  - `docker/run-linux.sh` — mounts `/tmp/.X11-unix`, Wayland socket if present, PipeWire/Pulse socket, and a named volume at the app's config + keyring paths; `--network host` recommended for LAN gateways (documented).
  - `docker/run-windows.ps1` — runs from PowerShell on Docker Desktop, which (≥4.11) auto-forwards the WSLg display and audio sockets into Linux containers with no bind mounts at all; the script therefore only sets env passthrough and the named volume. Gateway reachability on Windows is LAN-only (documented limitation — Windows Tailscale does not route into containers and no sidecar is added). Plus a `docker-compose.yml` per host type so the run command is one line.
- Persistence: named volume mounted over the app config dir and keyring dir; first-run wizard inside Ares is the enrollment path.

### USB live image (`usb/`)

- `usb/live-build/` — a live-build 2024 config (bookworm, amd64, `--binary-images hdd`-style RAW plus hybrid ISO output):
  - `auto/config` sets arch, distribution, mirror, boot options (auto-login kiosk, quiet), and the persistence mechanism (`--persistence` with a `persistence.conf` covering `/home`, `/etc/NetworkManager`, `/var/lib/tailscale`, and the Ares config dir).
  - `config/includes.chroot` layers: kiosk session (lightdm auto-login → Openbox or cage-style fullscreen session autostarting `/opt/ares/ares`), `tailscale` package + `tailscaled` enabled, `gnome-keyring` with the same auto-unlock policy as the container, `network-manager` + `network-manager-gnome` (nm-applet in the kiosk session for Wi-Fi), firmware packages for common Wi-Fi chips.
  - The Ares bundle is injected from `dist/bundle/` (built by `docker/build_bundle.sh`) into `/opt/ares` via a chroot hook — the image build never compiles the app itself.
- `usb/build_image.sh` — orchestrates: build bundle (or accept `--bundle <dir>`), run `lb build` inside a Debian 12 Docker container (live-build needs root; Docker is the only host requirement), emit `dist/ares-live-<ver>.img` + `.iso` + `SHA256SUMS`.
- `usb/write_usb.sh` — guarded `dd` helper: refuses anything that isn't a removable block device, prints the target, requires confirmation. It writes only the system partition(s) of the RAW image and **preserves an existing persistence partition**, so reflashing to upgrade Ares does not wipe saved gateway credentials, Wi-Fi profiles or Tailscale state. A `--full` flag rewrites the whole stick (fresh-start path).
- First boot on a machine: firmware Secure Boot must be disabled (the image is unsigned — the operator guide leads with this step and the real-hardware checklist includes it) → kiosk comes up → Ares first-run wizard → user enters gateway URL (LAN or Tailscale IP/MagicDNS). For headless-ish cases, `tailscale up --authkey=...` can be supplied via a `tailscale.key` file on the writable FAT partition of the RAW image before first boot (documented).
- `usb/qemu_smoke.sh` — boots the RAW image in qemu (`-snapshot`, headless VNC), waits for the Ares window (via the existing fixture-smoke approach or a screenshot OCR), proving the image boots and the app launches without touching real hardware.

### Docs

- `docs/portable-ares.md` — operator guide: build both artifacts, write the USB, first boot + gateway connection, container usage on Linux and Windows, persistence and security posture (what's stored where, keyring auto-unlock tradeoff), troubleshooting (no tray host, Wayland hotkey limits, Secret Service).

## Verification (what "done" means)

1. `docker/build_bundle.sh` produces a bundle whose `ldd` is clean and `SHA256SUMS` recorded.
2. `docker/Dockerfile` builds on this box; `docker/run-linux.sh` launches Ares under this host's display (or Xvfb in CI-style verification) and the existing `scripts/linux_fixture_smoke.py` passes against the containerized bundle.
3. `docker/Dockerfile.release` builds against the published v5.5.5 tarball with its published SHA-256 (v5.5.7 once it is published).
4. `usb/build_image.sh` produces a bootable RAW image; `usb/qemu_smoke.sh` boots it and shows the Ares window; persistence is proven by creating a marker file in `/home` and a Tailscale state file, rebooting the qemu instance, and seeing both survive.
5. Real-hardware checklist in `docs/portable-ares.md` (UEFI boot menu, Wi-Fi join, tailnet gateway connect) — executed by Jon, since no one else can.

## Left to the builder

- Exact kiosk session stack (lightdm+Openbox vs cage/Weston kiosk) — whichever gives a clean fullscreen Ares with working clipboard and keyring on Debian 12; document the pick.
- live-build persistence partition sizing (default proposal: 1 GB or 10% of stick, whichever smaller).
- Whether the hybrid ISO also ships (nice for Ventoy users; RAW is the primary artifact).
- qemu smoke's window-detection mechanism (xdotool/scrot+OCR per the existing fixture smoke precedent).
