#!/usr/bin/env bash
# Compile the PoC Kotlin program twice inside the emulated build container:
#  1) -produce static  -> /build/patha/libpoc.a + poc_api.h   (Path A input)
#  2) -produce program with -Xtemporary-files-dir -> out.bc    (Path B input)
# Also captures the golden output from the ordinary glibc .kexe build.
set -euo pipefail
source "$(dirname "$0")/env.sh"

docker exec "$KNC_CONTAINER" bash -c '
  set -e
  mkdir -p /build/patha /build/pathb/tmp
  /opt/kn/bin/konanc /work/src/kotlin/main.kt -produce static -o /build/patha/poc
  /opt/kn/bin/konanc /work/src/kotlin/main.kt -o /build/pathb/poc -Xtemporary-files-dir=/build/pathb/tmp
  ls -la /build/patha /build/pathb/tmp
  /build/pathb/poc.kexe > /work/tests/expected-output.txt
  /build/pathb/poc.kexe exit42 >/dev/null; rc=$?
  [ "$rc" = 42 ] && echo "exit42 branch OK"
'
echo "golden output:"; cat "$WORKSPACE/tests/expected-output.txt"
