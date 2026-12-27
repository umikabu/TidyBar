#!/bin/zsh
# Builds, signs and installs TidyBar into /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
# Keep this folder's path out of the finished app.
FLAGS=(-Xswiftc -file-prefix-map -Xswiftc "$PWD=.")
# The test and screenshot commands could press other apps' icons, so releases don't have them.
[[ -n "${TIDYBAR_TOOLS:-}" ]] && FLAGS+=(-Xswiftc -DTIDYBAR_TOOLS)
swift build -c release --product TidyBar "${FLAGS[@]}"
APP=build/TidyBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/TidyBar "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
python3 scripts/check-strings.py
cp -R Resources/en.lproj Resources/tr.lproj "$APP/Contents/Resources/"
cp LICENSE THIRD_PARTY.md "$APP/Contents/Resources/"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# A stable identity keeps the macOS permissions across builds; ad-hoc signing would lose them.
IDENTITY=${TIDYBAR_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/{print $2; exit}')}
codesign --force --options runtime --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
if [[ "${1:-}" != "--no-install" ]]; then
    pkill -TERM -x TidyBar && sleep 1.5 || true
    ditto "$APP" /Applications/TidyBar.app
    # Tells Finder and System Settings that the icon may have changed.
    touch /Applications/TidyBar.app
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/TidyBar.app
    # A launch right after the old copy quit or was replaced can be lost: try again until it runs.
    for _ in {1..10}; do
        open /Applications/TidyBar.app || true
        sleep 0.7
        pgrep -x TidyBar >/dev/null && exit 0
    done
    echo "TidyBar açılamadı." >&2
    exit 1
fi
