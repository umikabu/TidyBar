#!/bin/zsh
# Builds dist/TidyBar-<version>-arm64.dmg and its checksum. Signed ad hoc unless TIDYBAR_IDENTITY is set.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
unset TIDYBAR_TOOLS
TIDYBAR_IDENTITY=${TIDYBAR_IDENTITY:--} ./scripts/install.sh --no-install
./scripts/check-release.sh
DMG=TidyBar-$VERSION-arm64.dmg
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto build/TidyBar.app "$STAGE/TidyBar.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
hdiutil create -volname TidyBar -srcfolder "$STAGE" -ov -format UDZO "dist/$DMG" >/dev/null
(cd dist && shasum -a 256 "$DMG" >SHA256SUMS.txt && cat SHA256SUMS.txt)
