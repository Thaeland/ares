#!/usr/bin/env bash
# Build the shared Ares Linux bundle in Docker (Portable Ares, Task 1).
#
# Produces:
#   dist/bundle/            the build/linux/x64/release/bundle tree
#                           (ares executable, data/, lib/)
#   dist/SHA256SUMS-bundle  one sha256sum line per top-level bundle entry
#                           (directories hash their sorted per-file hashes)
#                           plus a combined "TREE <sha256>" line over every
#                           file hash in the bundle.
#
# Usage: docker/build_bundle.sh [--skip-build]
#   --skip-build   reuse the existing ares-bundle-build:local image
#
# Env overrides: FLUTTER_VERSION, FLUTTER_SHA256 (defaults pin Flutter 3.44.0).
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

FLUTTER_VERSION="${FLUTTER_VERSION:-3.44.0}"
# sha256 of flutter_linux_3.44.0-stable.tar.xz, taken from the official
# https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json
# The Dockerfile ARG itself has no default — this script is the pin.
FLUTTER_SHA256="${FLUTTER_SHA256:-e1ec95e6c550458a34de93580cb85dac24da0e9bedb9bb42811f050ac5a0c7d5}"
IMAGE="ares-bundle-build:local"

SKIP_BUILD=0
for arg in "$@"; do
  case "$arg" in
    --skip-build) SKIP_BUILD=1 ;;
    *) echo "usage: $0 [--skip-build]" >&2; exit 2 ;;
  esac
done

if [ "$SKIP_BUILD" -eq 0 ]; then
  docker build -f docker/Dockerfile.build \
    --build-arg FLUTTER_VERSION="$FLUTTER_VERSION" \
    --build-arg FLUTTER_SHA256="$FLUTTER_SHA256" \
    -t "$IMAGE" .
elif ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  echo "error: --skip-build given but image $IMAGE does not exist; run without --skip-build first" >&2
  exit 1
fi

# The bundle is built during the image build; a throwaway container is only a
# filesystem to copy it out of.
CID="$(docker create "$IMAGE")"
trap 'docker rm -f "$CID" >/dev/null 2>&1 || true' EXIT

rm -rf dist/bundle
mkdir -p dist
docker cp "$CID:/src/build/linux/x64/release/bundle" dist/bundle
docker rm "$CID" >/dev/null
trap - EXIT

(
  cd dist/bundle
  for entry in *; do
    [ -e "$entry" ] || continue
    if [ -f "$entry" ]; then
      sha256sum "$entry"
    else
      hash="$(find "$entry" -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | awk '{print $1}')"
      printf '%s  %s\n' "$hash" "$entry"
    fi
  done
  tree="$(find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | awk '{print $1}' | LC_ALL=C sort | sha256sum | awk '{print $1}')"
  printf 'TREE %s\n' "$tree"
) > dist/SHA256SUMS-bundle

echo "bundle: $(pwd)/dist/bundle"
du -sh dist/bundle
