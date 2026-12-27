#!/bin/zsh
# Stops a release that has a secret, a personal path, network code, test commands or a missing license.
set -euo pipefail
cd "$(dirname "$0")/.."
APP=build/TidyBar.app
BINARY=$APP/Contents/MacOS/TidyBar
fail() { echo "Release check failed: $1" >&2; exit 1; }

swift test 2>&1 | tail -1
SECRETS='gh[opsu]_[A-Za-z0-9]{20}|github_pat_|sk-[A-Za-z0-9_-]{20}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{30}|xox[abpr]-|BEGIN [A-Z ]*PRIVATE KEY|/Users/[a-z]+/|@(gmail|icloud|hotmail|outlook)\.'
for commit in $(git rev-list HEAD); do
    git grep -nIE "$SECRETS" "$commit" -- . ':!scripts/check-release.sh' && fail "secret or personal detail in the history"
done
git grep -nIE "$SECRETS" -- . ':!scripts/check-release.sh' && fail "secret or personal detail in the files"
strings -a "$BINARY" >build/strings.txt
grep -E "$SECRETS" build/strings.txt && fail "secret or personal detail in the app"
grep -E -- '--(bench|click|state|snapshots)|_hasActiveAppearance' build/strings.txt && fail "test commands in the app"
otool -L "$BINARY" | grep -E "Network|WebKit" && fail "network framework in the app"
nm -u "$BINARY" | grep -E "NSURLSession|NSURLConnection|_connect$|_socket$|_system$|_popen$|_posix_spawn" && fail "network or shell call in the app"
codesign --verify --strict --deep "$APP" || fail "signature"
# Read in full first: with pipefail, grep -q closing the pipe early would look like a failure.
[[ "$(codesign -dv "$APP" 2>&1)" == *runtime* ]] || fail "hardened runtime is off"
[[ -z "$(codesign -d --entitlements - --xml "$APP" 2>/dev/null)" ]] || fail "unexpected entitlements"
for file in LICENSE THIRD_PARTY.md; do cmp -s "$file" "$APP/Contents/Resources/$file" || fail "$file is missing from the app"; done
echo "Release check passed"
