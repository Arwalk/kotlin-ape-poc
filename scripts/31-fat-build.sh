#!/usr/bin/env bash
# Fat-APE stretch: build the aarch64 leg from Kotlin's linux_arm64 bitcode and
# fuse it with the existing x86_64 leg via apelink. The classic aarch64 blocker
# (cosmo reserves x28 as its TLS register) is dissolved by this pipeline:
# -ffixed-x28 is a stock clang flag and emulated TLS avoids TPIDR/x28 entirely.
# Usage: 31-fat-build.sh  (expects $BUILD_DIR/arm64/out.bc and the x86_64 leg
#         already built in $BUILD_DIR/pathb/)
set -euo pipefail
source "$(dirname "$0")/env.sh"

DIR="$BUILD_DIR/arm64"
LLVM=/usr/lib/llvm-19/bin
CC="$COSMO/bin/aarch64-unknown-cosmo-cc"
CXX="$COSMO/bin/aarch64-unknown-cosmo-c++"

# 1) bitcode -> textual IR (K/N-fork bitcode; use its own clang, emulated).
docker exec "$KNC_CONTAINER" \
  /root/.konan/dependencies/llvm-19-x86_64-linux-essentials-109/bin/clang-19 \
  -S -emit-llvm -o /build/arm64/out.ll -x ir /build/arm64/out.bc

# 1b) Same ThreadRegistry recursive-mutex patch as the x86_64 leg (the glibc
#     __kind offset and cosmo _word offset are identical on aarch64).
python3 - "$DIR/out.ll" <<'PYEOF'
import re, sys
path = sys.argv[1]
src = open(path).read()
def patch(m):
    body = m.group(0)
    # Counted replacements — fail loudly on drift instead of patching twice.
    if body.count(', i64 48') != 1:
        raise SystemExit(f"ThreadRegistryC2: expected exactly 1 ', i64 48' GEP, found {body.count(', i64 48')}")
    body = body.replace(', i64 48', ', i64 40')
    body, nstore = re.subn(r'store i32 1, ptr (%\d+), align 8', r'store i64 2, ptr \1, align 8', body)
    if nstore != 1:
        raise SystemExit(f'ThreadRegistryC2: expected exactly 1 kind-store, found {nstore}')
    return body
out, n = re.subn(r'define internal void @_ZN6kotlin2mm14ThreadRegistryC2Ev.*?\n}\n',
                 patch, src, flags=re.S)
if n != 1:
    raise SystemExit(f'ThreadRegistryC2 definition matched {n} times, expected 1')
open(path, 'w').write(out)
print('patched arm64 ThreadRegistry recursive-mutex init')
PYEOF

# 1c) Kotlin's IR functions carry baked "target-features" attributes which
#     OVERRIDE command-line -ffixed-x18/-ffixed-x28 during IR codegen — without
#     this, the object uses x28 (cosmo's TLS register) and corrupts cosmo's TLS
#     the moment Kotlin code runs. Inject the reservations into every function
#     and verify full coverage (a silently-unapplied reservation IS wall #6).
ntf=$(grep -c '"target-features"="' "$DIR/out.ll")
sed -i 's/"target-features"="/"target-features"="+reserve-x18,+reserve-x28,/g' "$DIR/out.ll"
npatched=$(grep -c '"target-features"="+reserve-x18,+reserve-x28,' "$DIR/out.ll")
if [ "$ntf" -eq 0 ] || [ "$npatched" -ne "$ntf" ]; then
  echo "FATAL: reserve-x18/x28 injection covered $npatched of $ntf target-features strings" >&2
  exit 1
fi

# 2) IR -> aarch64 object with cosmo-safe codegen (x18/x28 reserved for cosmo).
"$LLVM/clang" -c -O2 --target=aarch64-unknown-linux-gnu \
  -femulated-tls -ffixed-x18 -ffixed-x28 -fsigned-char -fno-pie \
  -fno-omit-frame-pointer -fno-optimize-sibling-calls -mno-omit-leaf-frame-pointer \
  -fpatchable-function-entry=7,6 \
  -o "$DIR/out_cosmo.o" "$DIR/out.ll"

# 2a) Verify on the object itself (wall-#6 evidence, same scan as reports/ M5):
#     the code must not touch cosmo's reserved registers at all.
nx28=$("$LLVM/llvm-objdump" -d "$DIR/out_cosmo.o" | { grep -ow 'x28' || true; } | wc -l)
nx18=$("$LLVM/llvm-objdump" -d "$DIR/out_cosmo.o" | { grep -ow 'x18' || true; } | wc -l)
if [ "$nx28" -ne 0 ] || [ "$nx18" -ne 0 ]; then
  echo "FATAL: out_cosmo.o uses reserved registers (x28: $nx28, x18: $nx18)" >&2
  exit 1
fi

# 2b) Scope libc-translation shims to the Kotlin object only (see 30-path-b).
"$COSMO/bin/aarch64-linux-cosmo-objcopy" --redefine-syms="$WORKSPACE/shim/redirect.map" "$DIR/out_cosmo.o"

# 3) Shims with the aarch64 cosmo compiler.
$CC -c -O2 -o "$DIR/knshim_misc.o"   "$WORKSPACE/shim/knshim_misc.c" -I"$WORKSPACE/shim"
$CC -c -O2 -o "$DIR/knshim_emutls.o" "$WORKSPACE/shim/knshim_emutls.c"
$CC -c -O2 -o "$DIR/knshim_wraps.o"  "$WORKSPACE/shim/knshim_wraps.c"
$CC -c -O2 -o "$DIR/knshim_const.o"  "$WORKSPACE/shim/knshim_const.c" -I"$WORKSPACE/shim"
# The konan sysroot's prebuilt libstdc++.a is x18-UNSAFE on aarch64 (cosmo
# reserves x18); use our cosmo-compiled GNU-ABI compat library instead.
$CXX -c -O2 -o "$DIR/knshim_gnucxx.o" "$WORKSPACE/shim/knshim_gnucxx.cc"

UFLAGS=$("$LLVM/llvm-nm" "$DIR/out_cosmo.o" \
  | awk '$1=="w"{print $2}' | sort -u | grep -E '^(pthread_|sched_|__pthread_)' \
  | sed 's/^/-Wl,-u,/' | tr '\n' ' ')

# shellcheck disable=SC2086
$CXX -o "$DIR/poc-arm" "$DIR/out_cosmo.o" "$DIR/knshim_misc.o" "$DIR/knshim_emutls.o" \
  "$DIR/knshim_wraps.o" "$DIR/knshim_const.o" "$DIR/knshim_gnucxx.o" \
  -Wl,--gc-sections $UFLAGS

ls -la "$DIR"/poc-arm*

# 4) Fuse both legs into one fat APE (invocation mirrors cosmocc's own).
"$COSMO/bin/apelink" -V -1 \
  -l "$COSMO/bin/ape-x86_64.elf" -l "$COSMO/bin/ape-aarch64.elf" \
  -M "$COSMO/bin/ape-m1.c" \
  -o "$BUILD_DIR/kotlin-poc-fat.com" \
  "$BUILD_DIR/pathb/poc-b.com.dbg" "$DIR/poc-arm"
ls -la "$BUILD_DIR/kotlin-poc-fat.com"
