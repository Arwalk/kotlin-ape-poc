#!/usr/bin/env bash
# Path B pipeline: Kotlin/Native out.bc -> cosmo-flagged object -> APE link.
# Usage: 30-path-b-build.sh <dir-containing-out.bc> [extra link args...]
# Produces <dir>/poc-b.com (+ .com.dbg) and an assimilated ELF <dir>/poc-b-elf.
set -euo pipefail
source "$(dirname "$0")/env.sh"

DIR="${1:?dir with out.bc}"; shift || true
CDIR="/build/${DIR#"$BUILD_DIR"/}"   # same dir as seen inside the container
LLVM=/usr/lib/llvm-19/bin
CC="$COSMO/bin/x86_64-unknown-cosmo-cc"
SYS="$KONAN_DATA_DIR/dependencies/x86_64-unknown-linux-gnu-gcc-8.3.0-glibc-2.19-kernel-4.9-2"
STDCPP="$SYS/x86_64-unknown-linux-gnu/lib64/libstdc++.a"

# 1) bitcode -> textual IR. Kotlin's fork of LLVM 19 writes bitcode that other
#    19.x builds reject ("Invalid record"), but its own clang can read it and
#    textual IR is portable. Runs emulated in the knc container (~2s).
docker exec "$KNC_CONTAINER" \
  /root/.konan/dependencies/llvm-19-x86_64-linux-essentials-109/bin/clang-19 \
  -S -emit-llvm -o "$CDIR/out.ll" -x ir "$CDIR/out.bc"

# 2) IR -> object with cosmo-safe codegen (native aarch64 clang, cross to x86_64):
#    - -femulated-tls: cosmo's TLS uses %gs:0x30 (patched GCC); stock clang can't
#      emit that, and %fs-based TLS crashes (no fs base). Emulated TLS routes all
#      TLS through __emutls_get_address (shim/knshim_emutls.c) — portable on every OS.
#    - -mno-red-zone: Windows x64 ABI has no red zone.
#    - -fno-pie: APE links are static non-PIE.
"$LLVM/clang" -c -O2 --target=x86_64-unknown-linux-gnu \
  -femulated-tls -mno-red-zone -mno-tls-direct-seg-refs -fno-pie \
  -fno-omit-frame-pointer -fno-optimize-sibling-calls -mno-omit-leaf-frame-pointer \
  -fpatchable-function-entry=18,16 \
  -o "$DIR/out_cosmo.o" "$DIR/out.ll"

# 3) Shims (cosmo headers).
$CC -c -O2 -o "$DIR/knshim_misc.o"   "$WORKSPACE/shim/knshim_misc.c" -I"$WORKSPACE/shim"
$CC -c -O2 -o "$DIR/knshim_emutls.o" "$WORKSPACE/shim/knshim_emutls.c"

# 4) Link. gthread code (inlined into the Kotlin bitcode and inside the sysroot
#    libstdc++.a members) references pthread functions as WEAK undefined; ld.bfd
#    does not extract archive members for weak refs, silently resolving them to 0.
#    Force-extract every pthread/sched symbol either object set references weakly.
UFLAGS=$({ "$LLVM/llvm-nm" "$STDCPP" 2>/dev/null; "$LLVM/llvm-nm" "$DIR/out_cosmo.o"; } \
  | awk '$1=="w"{print $2}' | sort -u | grep -E '^(pthread_|sched_|__pthread_)' \
  | sed 's/^/-Wl,-u,/' | tr '\n' ' ')

# shellcheck disable=SC2086
$CC -o "$DIR/poc-b.com" "$DIR/out_cosmo.o" "$DIR/knshim_misc.o" "$DIR/knshim_emutls.o" \
  "$STDCPP" -Wl,--gc-sections $UFLAGS "$@"

cp "$DIR/poc-b.com" "$DIR/poc-b-elf"
"$COSMO/bin/assimilate" -x -f "$DIR/poc-b-elf"
ls -la "$DIR/poc-b.com"
