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

# Checksum EVERYTHING shipped in dist/ (the headline artifacts plus the
# hand-added bisection binaries, ape-m1 and ape-m1.c), not just the four files
# this script copies — regenerating must never silently drop entries.
# Docs (*.md) are excluded so editing them doesn't invalidate the sums.
(cd "$DIST" && find . -maxdepth 1 -type f ! -name SHA256SUMS ! -name '*.md' -printf '%f\n' \
  | LC_ALL=C sort | xargs sha256sum > SHA256SUMS)

echo "--- format ---"
head -c 8 "$DIST/kotlin-poc.com" | od -c | head -1
file "$DIST/kotlin-poc.com"
ls -la "$DIST"
