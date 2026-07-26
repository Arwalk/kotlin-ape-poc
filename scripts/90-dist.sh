#!/usr/bin/env bash
# Package the final APE artifacts into dist/ for the user.
set -euo pipefail
source "$(dirname "$0")/env.sh"

FAT="$BUILD_DIR/kotlin-poc-fat.com"      # x86_64 + aarch64 fat APE (the headline artifact)
X86="$BUILD_DIR/pathb/poc-b.com"         # x86_64-only APE
DIST="$WORKSPACE/dist"
mkdir -p "$DIST"

cp "$FAT" "$DIST/kotlin-poc.com"
cp "$FAT" "$DIST/kotlin-poc.exe"         # same bytes; Windows wants the extension
cp "$X86" "$DIST/kotlin-poc-x86_64-only.com"
cp "$X86" "$DIST/kotlin-poc-linux-x86_64.elf"
"$COSMO/bin/assimilate" -x -f "$DIST/kotlin-poc-linux-x86_64.elf"
rm -f "$DIST/kotlin-poc-linux-x86_64.elf.bak"
chmod +x "$DIST"/kotlin-poc*

(cd "$DIST" && sha256sum kotlin-poc.com kotlin-poc.exe kotlin-poc-x86_64-only.com kotlin-poc-linux-x86_64.elf > SHA256SUMS)

echo "--- format ---"
head -c 8 "$DIST/kotlin-poc.com" | od -c | head -1
file "$DIST/kotlin-poc.com"
ls -la "$DIST"
