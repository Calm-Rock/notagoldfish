#!/bin/sh
# Builds Not A Goldfish and packs it into site/downloads/NotAGoldfish.dmg (drag-to-Applications).
# Ad-hoc signed, not notarized: on first launch macOS asks the user to allow it in Privacy & Security.
set -e
cd "$(dirname "$0")/.."
./build.sh
APP="$TMPDIR/onetask-build/Not A Goldfish.app"
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir -p site/downloads
rm -f site/downloads/NotAGoldfish.dmg
hdiutil create -volname "Not A Goldfish" -srcfolder "$STAGE" -format UDZO -ov site/downloads/NotAGoldfish.dmg >/dev/null
rm -rf "$STAGE"
ls -lh site/downloads/NotAGoldfish.dmg
