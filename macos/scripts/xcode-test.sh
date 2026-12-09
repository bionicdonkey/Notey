#!/bin/sh
#
# Builds the app universal (arm64 + x86_64) and runs the unit tests, on the Mac. Exits non-zero if
# a build fails, a test fails, or the test process crashes or times out.
#
#   sh scripts/xcode-test.sh
set -eu
cd "$(dirname "$0")/.."
export SPEC_ROOT="${SPEC_ROOT:-$(cd ../spec && pwd)}"
derived="${DERIVED_DATA:-.dd}"
arch="$(uname -m)"
logs="$derived/logs"
mkdir -p "$logs"

# Xcode caches the file list of a folder-synchronized group, so a file added since the last build
# is not compiled until the build graph is dropped. Drop it when the list of sources changed.
stamp="$derived/sources.stamp"
now="$(find App Tests Packages -name '*.swift' | LC_ALL=C sort | shasum | cut -d' ' -f1)"
if [ "$(cat "$stamp" 2>/dev/null || true)" != "$now" ]; then
    rm -rf "$derived/Build/Intermediates.noindex/XCBuildData"
    printf '%s' "$now" > "$stamp"
fi

# Runs a command with its output in a log, keeps its own exit status, and shows the lines that matter.
run() {
    name="$1"; pattern="$2"; shift 2
    log="$logs/$name.log"
    status=0
    "$@" > "$log" 2>&1 || status=$?
    grep -E "$pattern" "$log" | sort -u | head -60 || true
    if [ "$status" -ne 0 ]; then
        echo "xcode-test: $name failed (exit $status); full log: $log" >&2
        tail -15 "$log" >&2
        exit "$status"
    fi
}

echo "== swift packages"
for p in Packages/*; do
    run "package-$(basename "$p")" "error:|Executed [0-9]+ tests, with .* in " sh -c "cd '$p' && swift test"
done

# Start from a clean bundle: a test plugin left inside it by an earlier run is unsigned and fails signing.
rm -rf "$derived/Build/Products/Debug/Notey.app"

echo "== universal build (arm64 + x86_64)"
run build "error:|BUILD (SUCCEEDED|FAILED)" \
    xcodebuild -project Notey.xcodeproj -scheme Notey -configuration Debug \
        -derivedDataPath "$derived" ONLY_ACTIVE_ARCH=NO build
app="$derived/Build/Products/Debug/Notey.app"
archs="$(lipo -archs "$app/Contents/MacOS/Notey")"
echo "Notey: $archs"
case "$archs" in *arm64*x86_64*|*x86_64*arm64*) ;; *) echo "xcode-test: the app is not universal" >&2; exit 1 ;; esac

# Run the .xctest bundle directly: `xcodebuild test` needs testmanagerd, which refuses to start
# sessions while Developer mode is off; the direct run needs neither and tests the same code.
echo "== unit tests ($arch)"
run build-for-testing "error:|TEST BUILD (SUCCEEDED|FAILED)" \
    xcodebuild -project Notey.xcodeproj -scheme Notey -destination "platform=macOS,arch=$arch" \
        -derivedDataPath "$derived" build-for-testing
contents="$PWD/$derived/Build/Products/Debug/Notey.app/Contents"
export DYLD_FRAMEWORK_PATH="$contents/MacOS:$contents/Frameworks" DYLD_LIBRARY_PATH="$contents/MacOS"
run unit-tests "error:|Executed [0-9]+ tests?, with .* in [0-9.]+ \([0-9.]+\) seconds$" \
    perl -e 'alarm 600; exec @ARGV' xcrun xctest "$contents/PlugIns/NoteyUnitTests.xctest"
grep -Eq "Executed [1-9][0-9]* tests?, with 0 failures" "$logs/unit-tests.log" || { echo "xcode-test: no passing test summary" >&2; exit 1; }
echo "xcode-test: ok"
