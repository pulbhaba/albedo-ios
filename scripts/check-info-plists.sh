#!/usr/bin/env bash
# Checks that the Debug and Release Info.plists differ only in the App Transport
# Security exception that lets Debug builds reach the local stack over HTTP.
#
# Xcode cannot add a dictionary to an Info.plist for one configuration without
# plist preprocessing, which treats `//` in URLs as comments, so the two files
# stay separate and this check keeps them in step.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 - Albedo/Support/Info-Debug.plist Albedo/Support/Info.plist <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as file:
    debug = plistlib.load(file)
with open(sys.argv[2], "rb") as file:
    release = plistlib.load(file)

ats = debug.pop("NSAppTransportSecurity", None)
if ats != {"NSAllowsLocalNetworking": True}:
    sys.exit(f"{sys.argv[1]} must allow only local networking, not {ats!r}")
if "NSAppTransportSecurity" in release:
    sys.exit(f"{sys.argv[2]} must not have an App Transport Security exception")
if debug != release:
    keys = sorted(key for key in debug.keys() | release.keys() if debug.get(key) != release.get(key))
    sys.exit("The Debug and Release Info.plists differ in: " + ", ".join(keys))
print("Info.plists match apart from the Debug ATS exception.")
PY
