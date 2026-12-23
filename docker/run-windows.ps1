# run-windows.ps1 — run the Ares GUI container on a Windows host with
# Docker Desktop (Portable Ares, Task 8). PowerShell counterpart of
# docker/run-linux.sh.
#
# Usage (from the repo root):
#   .\docker\run-windows.ps1 [extra args passed through to /opt/ares/ares]
#
# Env overrides (same contract as run-linux.sh):
#   $env:ARES_IMAGE          image tag       (default ares:local)
#   $env:ARES_CONTAINER_NAME container name  (default ares-linux)
#   $env:ARES_CONFIG_VOLUME  named volume    (default ares-config)
#   $env:ARES_KEYRING_VOLUME named volume    (default ares-keyrings)
#   $env:ARES_DETACH=1       run detached (docker run -d) instead of attached
#
# Differences from run-linux.sh, both deliberate:
#   * NO socket mounts. Docker Desktop >= 4.11 runs containers under WSL2
#     with WSLg, which auto-forwards the display (X11 + Wayland) and audio
#     (PulseAudio) into Linux containers — no /tmp/.X11-unix or
#     $XDG_RUNTIME_DIR socket bind mounts are needed (they don't exist on
#     Windows anyway). DISPLAY/WAYLAND_DISPLAY/XDG_RUNTIME_DIR are passed
#     through only when set in the caller's shell; WSLg normally provides
#     the display env inside the container on its own.
#   * USER_UID/USER_GID are NOT needed on WSLg: a Windows host UID is
#     meaningless to the container, so the entrypoint keeps its 1000:1000
#     default and chowns the named volumes itself. Do not add --user here.
#   * No --network host (Docker Desktop has no Linux-style host network).
#     Gateway reach is therefore LAN-only: Windows Tailscale does not route
#     into containers and no sidecar is added — see the comment block in
#     docker/docker-compose.windows.yml and docs/portable-ares.md.
#
# NOTE: this script has not been executed on Windows (the build host is
# Linux without pwsh); it is a static mirror of run-linux.sh's contract.

$ErrorActionPreference = 'Stop'

$Image         = if ($env:ARES_IMAGE)         { $env:ARES_IMAGE }         else { 'ares:local' }
$Name          = if ($env:ARES_CONTAINER_NAME) { $env:ARES_CONTAINER_NAME } else { 'ares-linux' }
$ConfigVolume  = if ($env:ARES_CONFIG_VOLUME)  { $env:ARES_CONFIG_VOLUME }  else { 'ares-config' }
$KeyringVolume = if ($env:ARES_KEYRING_VOLUME) { $env:ARES_KEYRING_VOLUME } else { 'ares-keyrings' }

# Two named volumes (container contract): config and keyrings are separate
# volumes — aliasing one volume onto both paths is a defect. Credentials
# survive `docker rm` + re-run on the same volumes.
$dockerArgs = @(
  '--rm', '--init', '--name', $Name,
  '-v', "${ConfigVolume}:/home/ares/.config",
  '-v', "${KeyringVolume}:/home/ares/.local/share/keyrings"
)

# Optional env passthrough (WSLg usually supplies these itself). Pass each
# only when set — an empty -e value would override the container default.
foreach ($var in 'DISPLAY', 'WAYLAND_DISPLAY', 'XDG_RUNTIME_DIR') {
  if (Test-Path "env:$var") { $dockerArgs += @('-e', $var) }
}

if ($env:ARES_DETACH -eq '1') {
  $dockerArgs = @('run', '-d') + $dockerArgs
} elseif (-not [Console]::IsOutputRedirected) {
  # Attached with a real terminal: -it (mirrors run-linux.sh's `-t 1` check).
  $dockerArgs = @('run', '-it') + $dockerArgs
} else {
  # Non-interactive context (output redirected, scheduled task, CI): plain
  # `run` with no TTY flags — `docker run -it` there errors with
  # "the input device is not a TTY". Mirrors run-linux.sh's no-TTY fallback.
  $dockerArgs = @('run') + $dockerArgs
}
$dockerArgs += @($Image)
if ($args.Count -gt 0) { $dockerArgs += $args }

& docker @dockerArgs
exit $LASTEXITCODE
