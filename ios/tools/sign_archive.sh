#!/bin/bash
# The archive is built unsigned (no certificate on the runner), so it holds no record of the app's entitlements, and the export
# signs the app without them: 1.14.1 went out without Sign in with Apple. This puts the record in with an ad-hoc signature; the
# export replaces the signature with Apple's and keeps the entitlements.
# Usage: sign_archive.sh ARCHIVE          before the export
#        sign_archive.sh --check IPA      after it: fails when the signed app lacks one
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
want="$(mktemp -d)/release.entitlements"
# iCloud and push are in PeriopSignal.entitlements but have never been in a release. They stay out until the first iCloud sync
# is safe for a reader with two devices (PaperNotes and FavoritesStore replace this device's list with the other's).
python3 - "$here/../PeriopSignal/Resources/PeriopSignal.entitlements" "$want" <<'P'
import plistlib, sys
d = plistlib.load(open(sys.argv[1], "rb"))
plistlib.dump({k: d[k] for k in ("com.apple.developer.applesignin",) if k in d}, open(sys.argv[2], "wb"))
P
names() { python3 -c 'import plistlib,sys; print("\n".join(plistlib.load(open(sys.argv[1],"rb"))))' "$1"; }

if [ "$1" = "--check" ]; then
  t="$(mktemp -d)"; unzip -q "$2" -d "$t"
  codesign -d --entitlements "$t/signed.plist" --xml "$t"/Payload/*.app
  echo "Signed with:"; names "$t/signed.plist" | sed 's/^/  /'
  for k in $(names "$want"); do
    names "$t/signed.plist" | grep -qxF "$k" || { echo "::error::The signed app lacks $k. Nothing was uploaded."; exit 1; }
  done
  codesign --verify --deep --strict "$t"/Payload/*.app && echo "Signature is valid"
else
  app="$(ls -d "$1"/Products/Applications/*.app)"
  for inner in "$app"/Frameworks/* "$app"/PlugIns/*.appex; do [ ! -e "$inner" ] || codesign --force --sign - "$inner"; done
  codesign --force --sign - --entitlements "$want" "$app"
  echo "Recorded in the archive:"; names "$want" | sed 's/^/  /'
fi
