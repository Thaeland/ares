#!/usr/bin/env bash
# Ares container entrypoint (Portable Ares, Task 2).
#
# Credential posture (documented, intentional):
#   The container starts as root ONLY to prepare the environment (resize the
#   ares user to USER_UID/USER_GID, chown the fresh volume mounts), then drops
#   to the unprivileged user via setpriv. gnome-keyring-daemon is started with
#   --unlock fed an EMPTY password: the keyring exists so the app can persist
#   secrets on the ares-config volume across container recreation, but at
#   rest they are protected only by volume file permissions, not by a user
#   passphrase. This is the agreed kiosk posture for the portable container;
#   do not treat the keyring as secret-at-rest protection.
set -euo pipefail

USER_UID="${USER_UID:-1000}"
USER_GID="${USER_GID:-1000}"
export HOME=/home/ares
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/${USER_UID}}"

if [ "$(id -u)" -eq 0 ]; then
  # ---- root phase: user + ownership, then drop privileges ----

  # Create/resize the ares user to USER_UID/USER_GID. The image ships an
  # ares:ares 1000:1000 skeleton; here we adapt it to whatever the caller
  # asked for (run-linux.sh passes the host id -u / id -g).
  if ! id -u ares >/dev/null 2>&1; then
    if ! getent group "$USER_GID" >/dev/null && ! getent group ares >/dev/null; then
      groupadd -g "$USER_GID" ares
    fi
    if getent group "$USER_GID" >/dev/null; then
      useradd -m -u "$USER_UID" -g "$USER_GID" ares
    else
      groupadd -g "$USER_GID" ares
      useradd -m -u "$USER_UID" -g "$USER_GID" ares
    fi
  else
    cur_gid="$(id -g ares)"
    if [ "$cur_gid" != "$USER_GID" ]; then
      if getent group "$USER_GID" >/dev/null; then
        # A group already owns the wanted GID; just re-point ares at it.
        usermod -g "$USER_GID" ares
      else
        groupmod -g "$USER_GID" "$(id -gn ares)"
      fi
    fi
    cur_uid="$(id -u ares)"
    if [ "$cur_uid" != "$USER_UID" ]; then
      usermod -u "$USER_UID" ares
    fi
  fi

  mkdir -p /home/ares/.config /home/ares/.local/share/keyrings "$XDG_RUNTIME_DIR"
  # The volume mounts may be freshly created by docker (root-owned) or reused
  # with stale ownership; fix both before dropping privileges.
  chown -R "${USER_UID}:${USER_GID}" /home/ares
  chown "${USER_UID}:${USER_GID}" "$XDG_RUNTIME_DIR"
  chmod 700 "$XDG_RUNTIME_DIR"

  # Drop to the unprivileged user and re-enter this script's lower phase.
  exec setpriv --reuid "$USER_UID" --regid "$USER_GID" --clear-groups "$0" "$@"
fi

# ---- unprivileged phase: session bus, keyring, app ----
export USER=ares LOGNAME=ares

# If the inherited XDG_RUNTIME_DIR is not usable (host value not mounted),
# fall back to a private per-UID dir under /tmp.
if ! mkdir -p "$XDG_RUNTIME_DIR" 2>/dev/null || [ ! -w "$XDG_RUNTIME_DIR" ]; then
  XDG_RUNTIME_DIR="/tmp/ares-runtime-$(id -u)"
  mkdir -p "$XDG_RUNTIME_DIR"
fi
chmod 700 "$XDG_RUNTIME_DIR" 2>/dev/null || true

# Session D-Bus: ALWAYS a private bus at a dedicated path (container-bus, not
# `bus`), even if a host $XDG_RUNTIME_DIR is bind-mounted with its own session
# bus socket there — attaching to the host bus would silently move secrets
# into the host keyring and defeat volume durability. --fork is required:
# without it dbus-daemon runs in the foreground and blocks the entrypoint.
export DBUS_SESSION_BUS_ADDRESS="unix:path=${XDG_RUNTIME_DIR}/container-bus"
if [ ! -S "${XDG_RUNTIME_DIR}/container-bus" ]; then
  dbus-daemon --session --fork --address="$DBUS_SESSION_BUS_ADDRESS" --nopidfile
fi
for _ in $(seq 1 50); do
  [ -S "${XDG_RUNTIME_DIR}/container-bus" ] && break
  sleep 0.1
done

# Seed an empty-password login keyring when absent (template ships in the
# image; see docker/gen-login-keyring.py). gnome-keyring 42 never creates the
# login collection on its own headlessly, and libsecret stores fail with
# "Object does not exist at path collection/login" until it exists — without
# this, app credentials are never persisted at all.
kr_dir="${HOME}/.local/share/keyrings"
mkdir -p "$kr_dir"
if [ ! -f "${kr_dir}/login.keyring" ] && [ -f /usr/share/ares/login.keyring.template ]; then
  cp /usr/share/ares/login.keyring.template "${kr_dir}/login.keyring" || true
fi

# Unlock the login keyring with an empty password (see posture note at top).
# --daemonize prints KEY=VALUE lines; export them for the app. NOTE: the
# daemonized child inherits its stdout fd, so capturing via $(...) would
# block forever waiting for the pipe to close — write to a file instead.
kr_out="${XDG_RUNTIME_DIR}/keyring-env"
printf '' | gnome-keyring-daemon --daemonize --unlock >"$kr_out" 2>/dev/null || true
while IFS='=' read -r k v; do
  [ -n "$k" ] && export "$k=$v"
done < "$kr_out"

exec /opt/ares/ares "$@"
