#!/usr/bin/env bash
# Compile the PoC Kotlin program inside the emulated build container:
#  1) -produce static  -> /build/patha/libpoc.a + poc_api.h   (Path A input)
#  2) -produce program with -Xtemporary-files-dir -> out.bc    (Path B input, x86_64)
#  3) same with -target linux_arm64                -> out.bc    (fat-APE aarch64 leg;
#     needs the qemu-aarch64-static konan dependency pre-fetched by 03)
# The whole-program bitcode is copied from tmp/ to the directory root, which is
# where 30-path-b-build.sh and 31-fat-build.sh look for it.
# Also captures the golden output from the ordinary glibc .kexe build.
set -euo pipefail
source "$(dirname "$0")/env.sh"

docker exec "$KNC_CONTAINER" bash -c '
  set -e
  mkdir -p /build/patha /build/pathb/tmp /build/arm64/tmp
  /opt/kn/bin/konanc /work/src/kotlin/main.kt -produce static -o /build/patha/poc
  /opt/kn/bin/konanc /work/src/kotlin/main.kt -o /build/pathb/poc -Xtemporary-files-dir=/build/pathb/tmp
  /opt/kn/bin/konanc /work/src/kotlin/main.kt -target linux_arm64 -o /build/arm64/poc -Xtemporary-files-dir=/build/arm64/tmp
  cp /build/pathb/tmp/out.bc /build/pathb/out.bc
  cp /build/arm64/tmp/out.bc /build/arm64/out.bc
  ls -la /build/patha /build/pathb /build/arm64
  /build/pathb/poc.kexe > /work/tests/expected-output.txt
  rc=0; /build/pathb/poc.kexe exit42 >/dev/null || rc=$?
  if [ "$rc" != 42 ]; then echo "exit42 branch FAILED: rc=$rc (expected 42)"; exit 1; fi
  echo "exit42 branch OK"
'
echo "golden output:"; cat "$WORKSPACE/tests/expected-output.txt"
