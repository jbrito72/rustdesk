import re, sys
path = sys.argv[1]
src = open(path).read().split("\n")

DISABLE = ["generate-sbom", "build-for-windows-sciter", "build-rustdesk-ios",
           "build-rustdesk-android", "build-rustdesk-android-universal",
           "build-rustdesk-linux", "build-rustdesk-linux-drm", "build-rustdesk-linux-sciter",
           "build-appimage", "build-flatpak", "publish_unsigned", "publish-update-metadata"]
# publish-update-metadata job key is "publish-signed-update-metadata"
DISABLE = [("publish-signed-update-metadata" if j == "publish-update-metadata" else j) for j in DISABLE]

out, i, done = [], 0, set()
while i < len(src):
    line = src[i]
    m = re.match(r"^  ([A-Za-z0-9_-]+):\s*$", line)
    if m and m.group(1) in DISABLE:
        job = m.group(1); done.add(job)
        out.append(line); i += 1
        # walk job header until 'steps:' or a 4-space key block we care about
        replaced = False
        header = []
        while i < len(src) and not re.match(r"^    steps:", src[i]):
            header.append(src[i]); i += 1
        new = []
        for h in header:
            if re.match(r"^    if:", h):
                new.append("    if: ${{ false }} # custom fork: disabled"); replaced = True
            else:
                new.append(h)
        if not replaced:
            new.insert(0, "    if: ${{ false }} # custom fork: disabled")
        out.extend(new)
        continue
    out.append(line); i += 1

missing = set(DISABLE) - done
assert not missing, missing
text = "\n".join(out)

def drop(block_re, label):
    global text
    new, n = re.subn(block_re, "", text, count=1, flags=re.S)
    assert n == 1, label
    text = new

# TopMostWindow ARM entry
drop(r"          - \{\n              target: windows-11-arm,\n              platform: ARM64,\n            \}\n", "topmost arm")
# Windows flutter aarch64 entry
drop(r"          - \{\n              target: aarch64-pc-windows-msvc,\n              os: windows-11-arm,\n              arch: aarch64,\n              flutter-arch: arm64,.*?build-args: \"\",\n            \}\n", "win arm")
# macOS x86_64 entry
drop(r"          - \{\n              target: x86_64-apple-darwin,\n              os: macos-15-intel,.*?vcpkg-triplet: x64-osx,\n            \}\n", "mac intel")
# Re-sign the macOS app before the dmg is made (no Apple certificate here). Without it
# FlutterMacOS.framework's Team ID mismatches and the app aborts at launch. With the self-signed
# certificate (repo secrets) the designated requirement is the same on every build, so macOS keeps
# the Accessibility / Screen Recording grants across updates; without the secrets it signs ad-hoc.
ANCHOR = "      - name: create unsigned dmg\n"
assert text.count(ANCHOR) == 1, "create unsigned dmg anchor"
STEP = (
    "      - name: Sign app (custom fork, self-signed certificate with ad-hoc fallback)\n"
    "        if: env.UPLOAD_ARTIFACT == 'true' && env.MACOS_P12_BASE64 == null\n"
    "        env:\n"
    "          SELFSIGN_P12_BASE64: ${{ secrets.MACOS_SELFSIGN_P12_BASE64 }}\n"
    "          SELFSIGN_P12_PASSWORD: ${{ secrets.MACOS_SELFSIGN_P12_PASSWORD }}\n"
    "        run: bash .github/custom/sign-app.sh ./flutter/build/macos/Build/Products/Release/RustDesk.app ./flutter/macos/Runner/Release.entitlements\n"
    "\n"
)
text = text.replace(ANCHOR, STEP + ANCHOR, 1)

# Bake our own server host + public key into the sources right before the Windows
# and macOS builds (values come from the RD_SERVER_HOST / RD_SERVER_KEY repo variables).
SERVER_STEP = (
    "      - name: Bake in own RustDesk server (custom fork)\n"
    "        env:\n"
    "          RD_SERVER_HOST: ${{ vars.RD_SERVER_HOST }}\n"
    "          RD_SERVER_KEY: ${{ vars.RD_SERVER_KEY }}\n"
    "          RD_API_URL: ${{ vars.RD_API_URL }}\n"
    "        run: python3 .github/custom/apply_server.py\n"
    "\n"
)
for build_anchor in (
    "      - name: Build rustdesk\n        run: |\n          # Windows: build RustDesk\n",
    "      - name: Build rustdesk\n        run: |\n          if [ \"${{ matrix.job.target }}\" = \"aarch64-apple-darwin\" ]; then\n",
):
    assert text.count(build_anchor) == 1, "build anchor: " + build_anchor[:60]
    text = text.replace(build_anchor, SERVER_STEP + build_anchor, 1)

open(path, "w").write(text)
print("ok", sorted(done))
