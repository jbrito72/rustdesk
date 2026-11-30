#!/usr/bin/env bash
# Build the padded hbbs image for linux/amd64 from pinned upstream sources.
# Usage: deploy/hbbs-padded/build.sh [image-tag]     (default rd-hbbs:1.1.16-pad)
set -euo pipefail

TAG=1.1.16
COMMIT=73523b31cfd25d77dee862e6fc9f5e1fb5e485ef          # rustdesk-server 1.1.16
HBB_COMMON=83419b6549636ee39dacef7776c473f5802e08d6      # its libs/hbb_common submodule
IMG="${1:-rd-hbbs:${TAG}-pad}"

HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git clone --quiet --branch "$TAG" --recurse-submodules --shallow-submodules \
  https://github.com/rustdesk/rustdesk-server.git "$WORK/src"
[ "$(git -C "$WORK/src" rev-parse HEAD)" = "$COMMIT" ] || { echo "unexpected rustdesk-server commit" >&2; exit 1; }
[ "$(git -C "$WORK/src/libs/hbb_common" rev-parse HEAD)" = "$HBB_COMMON" ] || { echo "unexpected hbb_common commit" >&2; exit 1; }

for p in "$HERE"/patches/*.patch; do
  echo "applying $p"
  git -C "$WORK/src" apply "$p"
done

docker buildx build --platform linux/amd64 --build-context src="$WORK/src" -t "$IMG" --load "$HERE"
echo "built $IMG"
