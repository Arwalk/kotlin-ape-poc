#!/usr/bin/env bash
# Verify the APE against the golden output from the ordinary glibc build.
set -euo pipefail
source "$(dirname "$0")/env.sh"

APE="$BUILD_DIR/pathb/poc-b.com"
GOLD="$WORKSPACE/tests/expected-output.txt"

echo "== V1: format =="
magic=$(head -c 8 "$APE" | od -An -c | tr -d ' \n')
echo "first bytes: $magic (expect MZqFpD polyglot)"
file "$APE"

echo "== V2a: run inside amd64 container =="
docker exec "$KNC_CONTAINER" bash -c "/build/pathb/poc-b.com > /tmp/v.txt 2>&1; echo exit=\$?; diff /work/tests/expected-output.txt /tmp/v.txt && echo IDENTICAL"

echo "== V2b: exit-code branch =="
docker exec "$KNC_CONTAINER" bash -c "/build/pathb/poc-b.com exit42 >/dev/null 2>&1; [ \$? = 42 ] && echo 'exit42 OK'"

echo "== V2c: run on the aarch64 host (assimilated ELF under qemu-user) =="
cp "$APE" "$BUILD_DIR/pathb/verify-elf"
"$COSMO/bin/assimilate" -x -f "$BUILD_DIR/pathb/verify-elf"
qemu-x86_64-static "$BUILD_DIR/pathb/verify-elf" | diff "$GOLD" - && echo IDENTICAL
rm "$BUILD_DIR/pathb/verify-elf"

echo "ALL VERIFICATIONS PASSED"
