#!/usr/bin/env python3
"""Bake our own RustDesk server host + public key into the client sources.

The defaults live in the libs/hbb_common submodule (config.rs), so they cannot be
changed with a normal committed patch; CI runs this just before building.

Env:
  RD_SERVER_HOST  hostname of hbbs/hbbr, e.g. rd.example.com   (repo variable)
  RD_SERVER_KEY   contents of the server's id_ed25519.pub        (repo variable)

Fails loudly if either is missing: silently falling back to the public RustDesk
servers would be a nasty surprise on a fleet of client PCs.
"""
import os
import re
import sys

CONFIG = os.path.join("libs", "hbb_common", "src", "config.rs")

host = os.environ.get("RD_SERVER_HOST", "").strip()
key = os.environ.get("RD_SERVER_KEY", "").strip()

if not host or not key:
    sys.exit("RD_SERVER_HOST and RD_SERVER_KEY must be set (GitHub repo variables)")
if not re.fullmatch(r"[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?", host) or "." not in host:
    sys.exit("RD_SERVER_HOST does not look like a hostname")
# ed25519 public key = 32 bytes -> 44 base64 chars with one '=' of padding
if not re.fullmatch(r"[A-Za-z0-9+/]{43}=", key):
    sys.exit("RD_SERVER_KEY does not look like an ed25519 public key (44 base64 chars)")

with open(CONFIG, encoding="utf-8", newline="") as f:
    src = f.read()

src, n1 = re.subn(
    r'pub const RENDEZVOUS_SERVERS: &\[&str\] = &\[[^\]]*\];',
    'pub const RENDEZVOUS_SERVERS: &[&str] = &["%s"];' % host,
    src,
    count=1,
)
src, n2 = re.subn(
    r'pub const RS_PUB_KEY: &str = "[^"]*";',
    'pub const RS_PUB_KEY: &str = "%s";' % key,
    src,
    count=1,
)
if (n1, n2) != (1, 1):
    sys.exit("could not find RENDEZVOUS_SERVERS / RS_PUB_KEY in %s (upstream changed?)" % CONFIG)

with open(CONFIG, "w", encoding="utf-8", newline="") as f:
    f.write(src)

print("server baked in: host=%s key=%s...%s" % (host, key[:4], key[-4:]))

# Optional: our own API/panel URL. Without it the client falls back to
# https://admin.rustdesk.com, and because that host is "public" it then never sends
# heartbeat/sysinfo/audit anywhere. With it, clients report to our panel.
api_url = os.environ.get("RD_API_URL", "").strip().rstrip("/")
if api_url:
    if not re.fullmatch(r"https://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{2,5})?", api_url):
        sys.exit("RD_API_URL must be https://host[:port] with no path")
    common = os.path.join("src", "common.rs")
    with open(common, encoding="utf-8", newline="") as f:
        csrc = f.read()
    old = '"https://admin.rustdesk.com".to_owned()'
    if csrc.count(old) != 1:
        sys.exit("could not find the admin.rustdesk.com default in %s (upstream changed?)" % common)
    csrc = csrc.replace(old, '"%s".to_owned()' % api_url)
    with open(common, "w", encoding="utf-8", newline="") as f:
        f.write(csrc)
    print("api server baked in: %s" % api_url)
else:
    print("RD_API_URL not set: no API/panel baked in")
