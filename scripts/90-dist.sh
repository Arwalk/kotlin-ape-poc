#!/usr/bin/env bash
# Package the final APE artifacts into dist/ for the user.
set -euo pipefail
source "$(dirname "$0")/env.sh"

SRC="$BUILD_DIR/pathb/poc-b.com"
DIST="$WORKSPACE/dist"
mkdir -p "$DIST"

cp "$SRC" "$DIST/kotlin-poc.com"
cp "$SRC" "$DIST/kotlin-poc.exe"          # same bytes; Windows wants the extension
cp "$SRC" "$DIST/kotlin-poc-linux-x86_64.elf"
"$COSMO/bin/assimilate" -x -f "$DIST/kotlin-poc-linux-x86_64.elf"
rm -f "$DIST/kotlin-poc-linux-x86_64.elf.bak"
chmod +x "$DIST"/kotlin-poc*

(cd "$DIST" && sha256sum kotlin-poc.com kotlin-poc.exe kotlin-poc-linux-x86_64.elf > SHA256SUMS)

echo "--- format ---"
head -c 8 "$DIST/kotlin-poc.com" | od -c | head -1
file "$DIST/kotlin-poc.com" "$DIST/kotlin-poc-linux-x86_64.elf"
ls -la "$DIST"
