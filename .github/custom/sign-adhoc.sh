#!/usr/bin/env bash
# Ad-hoc re-sign of RustDesk.app so every component shares one (empty) signing
# identity. Needed because Flutter's prebuilt FlutterMacOS.framework carries the
# Flutter team's signature and the app binary is ad-hoc, so dyld refuses to load
# it ("mapping process and mapped file have different Team IDs"); also
# Contents/MacOS/service is added after Xcode signs, which breaks the seal.
# No hardened runtime (--options runtime): with ad-hoc signing it turns on
# library validation and the frameworks fail to load again.
# Usage: sign-adhoc.sh <RustDesk.app> <entitlements.plist>
set -euo pipefail
app_path=$1
entitlements=$2
sign_args=(--force --sign -)

frameworks_path="$app_path/Contents/Frameworks"
if [[ -d "$frameworks_path" ]]; then
  while IFS= read -r -d '' code; do
    if file -b "$code" | grep -q 'Mach-O'; then
      codesign "${sign_args[@]}" "$code"
    fi
  done < <(find "$frameworks_path" -type f -print0)

  while IFS= read -r -d '' framework; do
    codesign "${sign_args[@]}" "$framework"
  done < <(find "$frameworks_path" -depth -type d -name '*.framework' -print0)
fi

service_path="$app_path/Contents/MacOS/service"
if [[ -f "$service_path" ]]; then
  codesign "${sign_args[@]}" "$service_path"
fi

codesign "${sign_args[@]}" --generate-entitlement-der \
  --entitlements "$entitlements" "$app_path"
codesign --verify --deep --strict --verbose=2 "$app_path"
