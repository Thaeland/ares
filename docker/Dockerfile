# syntax=docker/dockerfile:1
# Portable Ares GUI container (Task 2): builds the shared Linux bundle and
# drops it onto the shared runtime base (docker/Dockerfile.runtime-base).
#
# Build order (runtime-base first so stage 2 resolves):
#   docker build -f docker/Dockerfile.runtime-base -t ares-runtime-base:local .
#   docker build -f docker/Dockerfile -t ares:local .
#
# Stage 1 replicates docker/Dockerfile.build so its layers share the
# ares-bundle-build:local build cache (same base, same ARG values, same
# COPY . /src context).

ARG RUNTIME_BASE=ares-runtime-base:local

# ---------- stage 1: bundle build (content matches docker/Dockerfile.build) ----------
FROM debian:12 AS builder

# Flutter 3.44.0 exactly (framework 559ffa3f75e7402d65a8def9c28389a9b2e6fe42,
# Dart 3.12.0) — the version pinned by docs/linux-runner.md and CI.
ARG FLUTTER_VERSION=3.44.0
# Unlike Dockerfile.build, this stage carries the pinned default (the same
# sha256 docker/build_bundle.sh uses for Flutter 3.44.0, from the official
# releases_linux.json) so `docker build -f docker/Dockerfile -t ares:local .`
# works without extra flags. Override with --build-arg FLUTTER_SHA256=...
# when bumping Flutter; the fail-fast check below still catches an empty pin.
ARG FLUTTER_SHA256=e1ec95e6c550458a34de93580cb85dac24da0e9bedb9bb42811f050ac5a0c7d5

# Fail fast (before any apt/download work) if the pin is missing.
RUN test -n "${FLUTTER_SHA256}" \
 || { echo "ERROR: --build-arg FLUTTER_SHA256 is required: the sha256 of flutter_linux_${FLUTTER_VERSION}-stable.tar.xz from releases_linux.json" >&2; exit 1; }

ENV DEBIAN_FRONTEND=noninteractive
ENV CI=true

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      git curl unzip xz-utils clang cmake ninja-build pkg-config \
      libunwind-dev libgtk-3-dev libsecret-1-dev libgstreamer1.0-dev \
      libgstreamer-plugins-base1.0-dev libx11-dev desktop-file-utils file \
      ca-certificates \
 && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL --retry 3 -o /tmp/flutter.tar.xz \
      "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
 && echo "${FLUTTER_SHA256}  /tmp/flutter.tar.xz" | sha256sum -c - \
 && tar -xJf /tmp/flutter.tar.xz -C /opt \
 && rm -f /tmp/flutter.tar.xz \
 && git config --global --add safe.directory /opt/flutter

ENV PATH="/opt/flutter/bin:${PATH}"

WORKDIR /src
COPY . /src

RUN flutter config --enable-linux-desktop \
 && flutter pub get --enforce-lockfile \
 && flutter build linux --release --no-pub

# ---------- stage 2: runtime (shared base; entrypoint + ENTRYPOINT inherited) ----------
FROM ${RUNTIME_BASE}

# Shared bundle from stage 1 (Task 1 layout: ares, ares-pty, data/, lib/, share/).
COPY --from=builder /src/build/linux/x64/release/bundle /opt/ares

# Desktop integration. Paths verified against the repo: the desktop entry
# lives at linux/packaging/com.hermesagent.ares.desktop; the hicolor icon
# set ships inside the bundle at share/icons/hicolor/.
COPY linux/packaging/com.hermesagent.ares.desktop /usr/share/applications/
COPY --from=builder /src/build/linux/x64/release/bundle/share/icons/hicolor /usr/share/icons/hicolor
