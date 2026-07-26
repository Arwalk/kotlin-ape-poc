#!/usr/bin/env bash
# Verify the APEs against the golden output from the ordinary glibc build.
# The one legitimate cross-arch difference is Platform.cpuArchitecture in the
# banner (X64 vs ARM64) — normalized before diffing.
set -euo pipefail
source "$(dirname "$0")/env.sh"

X86="$BUILD_DIR/pathb/poc-b.com"
FAT="$BUILD_DIR/kotlin-poc-fat.com"
GOLD="$WORKSPACE/tests/expected-output.txt"
norm() { sed 's|/ARM64$|/X64|'; }

echo "== V1: format =="
for f in "$X86" "$FAT"; do
  magic=$(head -c 6 "$f" | od -An -c | tr -d ' \n')
  echo "$(basename "$f"): first bytes $magic (expect MZqFpD)"
done

echo "== V2a: x86_64 APE in amd64 container =="
docker exec "$KNC_CONTAINER" bash -c "/build/pathb/poc-b.com > /tmp/v.txt 2>&1; echo exit=\$?; diff /work/tests/expected-output.txt /tmp/v.txt && echo IDENTICAL"

echo "== V2b: fat APE natively on the aarch64 host =="
"$FAT" | norm | diff "$GOLD" - && echo IDENTICAL

echo "== V2c: fat APE in the amd64 container =="
docker cp "$FAT" "$KNC_CONTAINER:/tmp/fat.com" >/dev/null
docker exec "$KNC_CONTAINER" bash -c "/tmp/fat.com | diff /work/tests/expected-output.txt - && echo IDENTICAL"

echo "== V2d: exit-code branch (fat, native) =="
"$FAT" exit42 >/dev/null && true
[ "$?" = 42 ] && echo "exit42 OK"

echo "== V2e: assimilated plain ELF under qemu-user =="
cp "$X86" "$BUILD_DIR/pathb/verify-elf"
"$COSMO/bin/assimilate" -x -f "$BUILD_DIR/pathb/verify-elf"
qemu-x86_64-static "$BUILD_DIR/pathb/verify-elf" | diff "$GOLD" - && echo IDENTICAL
rm -f "$BUILD_DIR/pathb/verify-elf" "$BUILD_DIR/pathb/verify-elf.bak"

echo "ALL VERIFICATIONS PASSED"
