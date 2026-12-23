#!/usr/bin/env bash
# Run the Ares Linux GUI container on the host (Portable Ares, Task 2).
#
# Display/audio: passes DISPLAY / WAYLAND_DISPLAY / XDG_RUNTIME_DIR through
# and bind-mounts the X11 socket, the Wayland socket (when set), and the
# PipeWire/Pulse sockets under $XDG_RUNTIME_DIR when they exist.
#
# Non-root posture: the container starts as root and the entrypoint drops to
# USER_UID/USER_GID (the host id -u / id -g, passed below) so it can chown a
# fresh ares-config volume — do NOT add docker --user here.
#
# Usage: docker/run-linux.sh [extra args passed through to /opt/ares/ares]
# Env overrides:
#   ARES_IMAGE           image tag            (default ares:local)
#   ARES_CONTAINER_NAME  container name       (default ares-linux)
#   ARES_CONFIG_VOLUME   named volume         (default ares-config)
#   ARES_KEYRING_VOLUME  named volume         (default ares-keyrings)
#   ARES_DETACH=1        run detached (docker run -d) instead of attached
set -euo pipefail

IMAGE="${ARES_IMAGE:-ares:local}"
NAME="${ARES_CONTAINER_NAME:-ares-linux}"
CONFIG_VOLUME="${ARES_CONFIG_VOLUME:-ares-config}"
KEYRING_VOLUME="${ARES_KEYRING_VOLUME:-ares-keyrings}"

ARGS=(--rm --init --name "$NAME"
  -e DISPLAY -e WAYLAND_DISPLAY -e XDG_RUNTIME_DIR
  -e USER_UID="$(id -u)" -e USER_GID="$(id -g)"
  # --network host so the app can reach gateways on the LAN (bridge/NAT
  # networking would hide LAN gateway addresses from the container).
  --network host
  -v /tmp/.X11-unix:/tmp/.X11-unix
  # Two named volumes (container contract): config and keyrings are separate
  # volumes — aliasing one volume onto both paths is a defect (shared inode
  # surprises); credentials survive `docker rm` + re-run on the same volumes.
  -v "${CONFIG_VOLUME}:/home/ares/.config"
  -v "${KEYRING_VOLUME}:/home/ares/.local/share/keyrings")

if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -n "${XDG_RUNTIME_DIR:-}" ] \
   && [ -S "${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}" ]; then
  ARGS+=(-v "${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}:${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}")
fi
for sock in pulse/native pipewire-0 pipewire-0-manager; do
  if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -S "${XDG_RUNTIME_DIR}/${sock}" ]; then
    ARGS+=(-v "${XDG_RUNTIME_DIR}/${sock}:${XDG_RUNTIME_DIR}/${sock}")
  fi
done

if [ "${ARES_DETACH:-0}" = 1 ]; then
  exec docker run -d "${ARGS[@]}" "$IMAGE" "$@"
elif [ -t 1 ]; then
  exec docker run -it "${ARGS[@]}" "$IMAGE" "$@"
else
  exec docker run "${ARGS[@]}" "$IMAGE" "$@"
fi
