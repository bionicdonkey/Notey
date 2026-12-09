#!/bin/sh
#
# Launches the built app on the Mac with the files given, lets it settle, and writes a PNG of its
# window (the app renders itself; no Screen Recording permission needed).
#
#   sh scripts/snapshot.sh out.png [file...]
#
# Uses a throwaway session folder, so it never touches the real session.
set -eu
cd "$(dirname "$0")/.."
out="$1"; shift
app="${DERIVED_DATA:-.dd}/Build/Products/Debug/Notey.app/Contents/MacOS/Notey"
session="$(mktemp -d)"
pkill -x Notey 2>/dev/null || true
NOTEY_SESSION_DIR="$session" NOTEY_SNAPSHOT="$out" "$app" "$@" > "$session/run.log" 2>&1 || true
rm -rf "$session"
[ -s "$out" ] || { echo "snapshot: no image written" >&2; exit 1; }
echo "snapshot: $out"
