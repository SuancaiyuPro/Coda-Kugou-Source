#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd "$ROOT"
D="$TMP/Coda-MusicCore-0.3.0"
mkdir -p "$D/ios-probe" "$D/source" "$D/MusicBot-Go"
cp -R coda "$D/"
cp -R ios-probe/mobile "$D/ios-probe/"
cp coda/README.md "$D/README.md"
git -C source archive HEAD | tar xf - -C "$D/source"
git -C "$TMP/upstream" archive HEAD | tar xf - -C "$D/MusicBot-Go"
cp "$TMP/upstream/go.mod" "$D/pinned.mod"
cp "$TMP/upstream/go.sum" "$D/pinned.sum"
git rev-parse HEAD > "$D/overlay.commit"
git -C source rev-parse HEAD > "$D/coda.commit"
git -C "$TMP/upstream" rev-parse HEAD > "$D/musicbot.commit"
cd "$TMP"
zip -qry "$ROOT/dist/Coda-MusicCore-0.3.0-source.zip" Coda-MusicCore-0.3.0
cd "$ROOT/dist"
shasum -a 256 *.ipa *.zip > diagnostics.txt
cat diagnostics.txt
if test -f "$ROOT/coda/smoke.sh"; then bash "$ROOT/coda/smoke.sh"; fi
