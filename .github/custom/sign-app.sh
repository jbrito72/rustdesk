#!/usr/bin/env bash
# Re-sign RustDesk.app so every component shares ONE signing identity.
#
# Why: Flutter's prebuilt FlutterMacOS.framework carries the Flutter team's signature while the
# app binary is signed locally, and dyld refuses to load it ("mapping process and mapped file have
# different Team IDs"); Contents/MacOS/service is also added after Xcode signs, which breaks the
# seal. Re-signing everything with a single identity fixes both.
#
# Identity:
#   - SELFSIGN_P12_BASE64 + SELFSIGN_P12_PASSWORD set -> sign with that self-signed certificate.
#     The designated requirement is then  identifier "<bundle id>" and certificate leaf = H"<hash>",
#     identical for every build, so macOS keeps the Accessibility / Screen Recording grants across
#     updates (an ad-hoc signature is bound to the exact cdhash and loses them on every build).
#   - otherwise -> ad-hoc ("-"), as before.
#
# No hardened runtime (--options runtime): with a non-Apple identity it turns on library validation
# and the frameworks fail to load again.
#
# Usage: sign-app.sh <RustDesk.app> <entitlements.plist>
set -euo pipefail
app_path=$1
entitlements=$2

identity="-"
keychain_args=()
cleanup() { :; }

if [[ -n "${SELFSIGN_P12_BASE64:-}" ]]; then
  : "${SELFSIGN_P12_PASSWORD:?SELFSIGN_P12_PASSWORD is required with SELFSIGN_P12_BASE64}"
  work="$(mktemp -d)"
  kc="$work/selfsign.keychain-db"
  kc_pw="$(openssl rand -hex 16)"
  cleanup() { security delete-keychain "$kc" >/dev/null 2>&1 || true; rm -rf "$work"; }
  trap cleanup EXIT

  python3 -c 'import base64,os,sys; open(sys.argv[1],"wb").write(base64.b64decode(os.environ["SELFSIGN_P12_BASE64"]))' "$work/id.p12"
  security create-keychain -p "$kc_pw" "$kc"
  security set-keychain-settings -lut 3600 "$kc"
  security unlock-keychain -p "$kc_pw" "$kc"
  security import "$work/id.p12" -k "$kc" -P "$SELFSIGN_P12_PASSWORD" -T /usr/bin/codesign -f pkcs12 >/dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k "$kc_pw" "$kc" >/dev/null
  # explicit hash of the imported identity (the cert is self-signed, so not "valid" per `-v`)
  identity="$(security find-identity -p codesigning "$kc" | awk '/^ *[0-9]+\) [0-9A-F]{40}/ {print $2; exit}')"
  [[ -n "$identity" ]] || { echo "no code-signing identity found in the imported p12" >&2; exit 1; }
  # How codesign gets to the key. `arg` (--keychain) worked on a desktop macOS but failed on the
  # macos-15 runner with "The specified item could not be found in the keychain"; the other modes
  # are CI-only (they change the user's keychain search list / default keychain / trust settings)
  # and exist so .github/workflows/sign-test.yml can find which one works there.
  mode="${SIGN_KEYCHAIN_MODE:-arg}"
  case "$mode" in
    arg)
      keychain_args=(--keychain "$kc") ;;
    list|default|trust)
      existing="$(security list-keychains -d user | tr -d '"' | tr '\n' ' ')"
      # shellcheck disable=SC2086
      security list-keychains -d user -s "$kc" $existing
      if [[ "$mode" != list ]]; then security default-keychain -d user -s "$kc"; fi
      if [[ "$mode" == trust ]]; then
        openssl pkcs12 -in "$work/id.p12" -clcerts -nokeys -passin env:SELFSIGN_P12_PASSWORD -out "$work/cert.pem"
        sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$work/cert.pem"
      fi ;;
    *) echo "unknown SIGN_KEYCHAIN_MODE=$mode" >&2; exit 1 ;;
  esac
  echo "signing with self-signed identity ${identity:0:8}... (keychain mode: $mode)"
else
  echo "signing ad-hoc (no SELFSIGN_P12_BASE64)"
fi

sign_args=(--force --sign "$identity" --timestamp=none "${keychain_args[@]+"${keychain_args[@]}"}")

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

codesign "${sign_args[@]}" --generate-entitlement-der --entitlements "$entitlements" "$app_path"
codesign --verify --deep --strict --verbose=2 "$app_path"
echo "designated requirement:"
codesign -d -r- "$app_path" 2>&1 | grep -E '^designated' || true
