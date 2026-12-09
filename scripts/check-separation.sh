#!/bin/sh
#
# Keeps the Linux app (Rust, GTK) and the macOS app (Swift) from growing hidden dependencies on
# each other. Both may read spec/; neither may reach into the other.
#
#   scripts/check-separation.sh
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
failed=0
fail() { echo "separation: $1" >&2; failed=1; }

if git rev-parse --git-dir > /dev/null 2>&1; then
    files="$(git ls-files --cached --others --exclude-standard)"
else
    files="$(find . -type f -not -path './.git/*' -not -path './target/*' | sed 's|^\./||')"
fi

# macos/ must not point at the Linux app. A text search is blunt on purpose.
for f in $(printf '%s\n' "$files" | grep '^macos/' || true); do
    [ -f "$f" ] || continue
    if grep -InE '\.\./(src|tests|resources|packaging)([/"[:space:]]|$)' "$f" > /dev/null 2>&1; then
        fail "$f refers to the Linux app:"
        grep -InE '\.\./(src|tests|resources|packaging)([/"[:space:]]|$)' "$f" >&2 || true
    fi
done

# The Linux app must not read anything under macos/.
for f in $(printf '%s\n' "$files" | grep -E '^(src|tests|resources|packaging)/|^Cargo\.toml$|^scripts/' | grep -v '^scripts/check-separation.sh$' || true); do
    [ -f "$f" ] || continue
    if grep -In 'macos/' "$f" > /dev/null 2>&1; then
        fail "$f refers to macos/:"
        grep -In 'macos/' "$f" >&2 || true
    fi
done

[ "$failed" -eq 0 ] && echo "separation: ok"
exit "$failed"
