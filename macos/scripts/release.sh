#!/bin/sh
#
# Builds the release: a universal (arm64 + x86_64) app, ad-hoc signed, packed into a .dmg. Runs on
# the Mac.
#
#   sh scripts/release.sh [--version X.Y.Z]
#
# There is no Apple Developer ID behind this build, so the app is not notarized and Gatekeeper will
# refuse it at first launch: the person installing it has to allow it once (see the text file the
# disk image carries, and the README). That is deliberate and stated, not worked around.
#
# The version is read from MARKETING_VERSION (macos/tools/gen-xcodeproj.py, which takes it from
# Cargo.toml). --version asserts that it matches, which is how the tag build checks that `vX.Y.Z`
# names what it builds.
set -eu

cd "$(dirname "$0")/.."
project="Notey.xcodeproj"
app_name="Notey"
out="${RELEASE_DIR:-build/release}"

expected=""
while [ $# -gt 0 ]; do
    case "$1" in
        --version) expected="$2"; shift 2 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

version="$(xcodebuild -project "$project" -scheme Notey -showBuildSettings 2>/dev/null | awk '/ MARKETING_VERSION = /{print $3; exit}')"
[ -n "$version" ] || { echo "release: cannot read MARKETING_VERSION" >&2; exit 1; }
if [ -n "$expected" ] && [ "$expected" != "$version" ]; then
    echo "release: the tag says $expected but the project builds $version" >&2
    exit 1
fi

rm -rf "$out"
mkdir -p "$out"

echo "== archive $version (arm64 + x86_64)"
status=0
xcodebuild -project "$project" -scheme Notey -configuration Release -archivePath "$out/Notey.xcarchive" \
    ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="-" \
    archive > "$out/archive.log" 2>&1 || status=$?
grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)" "$out/archive.log" | sort -u || true
[ "$status" -eq 0 ] || { echo "release: the archive failed; log: $out/archive.log" >&2; tail -15 "$out/archive.log" >&2; exit 1; }
app="$out/Notey.xcarchive/Products/Applications/$app_name.app"
[ -d "$app" ] || { echo "release: the archive has no app" >&2; exit 1; }

echo "== architectures"
archs="$(lipo -archs "$app/Contents/MacOS/$app_name")"
echo "$app_name: $archs"
case "$archs" in *arm64*x86_64*|*x86_64*arm64*) ;; *) echo "release: $app_name is not universal" >&2; exit 1 ;; esac
# Nothing in the bundle may point at this machine.
# A universal binary prints one "(architecture ...):" header per slice; only the indented lines are libraries.
if otool -L "$app/Contents/MacOS/$app_name" | grep -E '^[[:space:]]' | grep -Ev '^\s+(/System/Library/|/usr/lib/|@rpath/|@executable_path/)'; then
    echo "release: the app links a library from outside the system" >&2
    exit 1
fi

echo "== sign (ad-hoc)"
codesign --force --sign - "$app"
codesign --verify --strict --verbose=2 "$app"

echo "== disk image"
stage="$out/stage"
mkdir -p "$stage"
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
cat > "$stage/How to open Notey.txt" <<'TXT'
Notey is not signed with an Apple Developer ID, so macOS blocks it the first time.

1. Drag Notey into Applications.
2. Open it once. macOS says it can't verify it; click Done.
3. Open System Settings > Privacy & Security, scroll down to "Notey was blocked",
   and click Open Anyway. Confirm with your password.

Or, in Terminal, remove the quarantine flag and open it normally:

    xattr -dr com.apple.quarantine /Applications/Notey.app

You only have to do this once.
TXT
dmg="$out/Notey-$version.dmg"
hdiutil create -volname "$app_name $version" -srcfolder "$stage" -ov -format UDZO "$dmg" > /dev/null
(cd "$out" && shasum -a 256 "Notey-$version.dmg" | tee "Notey-$version.dmg.sha256")
echo "release: $dmg (universal, ad-hoc signed, NOT notarized)"
