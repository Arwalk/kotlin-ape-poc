#!/usr/bin/env bash
# Path B pipeline: Kotlin/Native out.bc -> cosmo-flagged object -> APE link.
# Usage: 30-path-b-build.sh <dir-containing-out.bc> [extra link args...]
# Produces <dir>/poc-b.com (+ .com.dbg) and an assimilated ELF <dir>/poc-b-elf.
set -euo pipefail
source "$(dirname "$0")/env.sh"

DIR="${1:?dir with out.bc}"; shift || true
BC="$DIR/out.bc"
[ -f "$BC" ] || BC="$DIR/tmp/out.bc"   # konanc's -Xtemporary-files-dir location
[ -f "$BC" ] || { echo "FATAL: no out.bc in $DIR or $DIR/tmp (run 10-build-kotlin.sh first)" >&2; exit 1; }
CDIR="/build/${DIR#"$BUILD_DIR"/}"   # same dir as seen inside the container
CBC="/build/${BC#"$BUILD_DIR"/}"
LLVM=/usr/lib/llvm-19/bin
CC="$COSMO/bin/x86_64-unknown-cosmo-cc"
CXX="$COSMO/bin/x86_64-unknown-cosmo-c++"

# 1) bitcode -> textual IR. Kotlin's fork of LLVM 19 writes bitcode that other
#    19.x builds reject ("Invalid record"), but its own clang can read it and
#    textual IR is portable. Runs emulated in the knc container (~2s).
docker exec "$KNC_CONTAINER" \
  /root/.konan/dependencies/llvm-19-x86_64-linux-essentials-109/bin/clang-19 \
  -S -emit-llvm -o "$CDIR/out.ll" -x ir "$CBC"

# 1b) IR patch: ThreadRegistry's std::recursive_mutex. GNU libstdc++ constructs
#     it by storing glibc's __kind=1 at mutex+16; cosmo keeps the type in a
#     u64 _word at mutex+8 where 2 means RECURSIVE (and glibc's 1 means NORMAL
#     to cosmo → self-deadlock in initRuntime). Rewrite the constructor store.
python3 - "$DIR/out.ll" <<'PYEOF'
import re, sys
path = sys.argv[1]
src = open(path).read()
def patch(m):
    body = m.group(0)
    # Counted replacements: a second occurrence of either pattern would mean
    # the constructor's shape drifted — fail loudly instead of patching both.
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
print('patched ThreadRegistry recursive-mutex init (glibc kind=1 -> cosmo _word=2)')
PYEOF

# 1c) Windows x64 has no red zone. Kotlin's IR functions carry their own
#     attribute groups which override command-line -mno-red-zone during IR
#     codegen — inject the noredzone attribute into every group, and verify
#     the injection covered every group (a silently-unapplied attribute is
#     exactly the wall-#6 failure mode).
ngroups=$(grep -c '^attributes #' "$DIR/out.ll")
sed -i 's/^attributes #\([0-9]*\) = { /attributes #\1 = { noredzone /' "$DIR/out.ll"
npatched=$(grep -c '^attributes #[0-9]* = { noredzone ' "$DIR/out.ll")
if [ "$ngroups" -eq 0 ] || [ "$npatched" -ne "$ngroups" ]; then
  echo "FATAL: noredzone injection covered $npatched of $ngroups attribute groups" >&2
  exit 1
fi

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

# 2a) Verify the codegen properties on the object itself (wall-#1 evidence,
#     same scan as reports/ M5): emulated TLS must leave zero %fs: accesses.
nfs=$("$LLVM/llvm-objdump" -d "$DIR/out_cosmo.o" | grep -c '%fs:' || true)
if [ "$nfs" -ne 0 ]; then
  echo "FATAL: out_cosmo.o still contains $nfs %fs:-relative instructions" >&2
  exit 1
fi

# 2b) Scope the libc-translation shims to the KOTLIN object only: rename the
#     constant-taking symbols inside it (mmap -> knshim_mmap, ...). This must
#     NOT be done with -Wl,--wrap, which is link-global and also intercepts
#     cosmo-internal callers (their args are cosmo-semantic, not glibc) —
#     that mistranslation crashed cosmo's early fd-table init on macOS.
"$COSMO/bin/x86_64-linux-cosmo-objcopy" --redefine-syms="$WORKSPACE/shim/redirect.map" "$DIR/out_cosmo.o"

# 3) Shims (cosmo headers).
$CC -c -O2 -o "$DIR/knshim_misc.o"   "$WORKSPACE/shim/knshim_misc.c" -I"$WORKSPACE/shim"
$CC -c -O2 -o "$DIR/knshim_emutls.o" "$WORKSPACE/shim/knshim_emutls.c"
$CC -c -O2 -o "$DIR/knshim_wraps.o"  "$WORKSPACE/shim/knshim_wraps.c"
$CC -c -O2 -o "$DIR/knshim_const.o"  "$WORKSPACE/shim/knshim_const.c" -I"$WORKSPACE/shim"
# GNU-libstdc++-ABI surface (22 symbols, measured) implemented on cosmo — replaces
# the konan sysroot's prebuilt libstdc++.a (which is x18-unsafe on aarch64).
$CXX -c -O2 -o "$DIR/knshim_gnucxx.o" "$WORKSPACE/shim/knshim_gnucxx.cc"


# 4) Link. gthread code inlined into the Kotlin bitcode references pthread
#    functions as WEAK undefined; ld.bfd does not extract archive members for
#    weak refs, silently resolving them to 0. Force-extract every pthread/sched
#    symbol the Kotlin object references weakly. (Since knshim_gnucxx.cc
#    replaced the sysroot's prebuilt libstdc++.a, out_cosmo.o is the only
#    link input with such weak references.)
UFLAGS=$("$LLVM/llvm-nm" "$DIR/out_cosmo.o" \
  | awk '$1=="w"{print $2}' | sort -u | grep -E '^(pthread_|sched_|__pthread_)' \
  | sed 's/^/-Wl,-u,/' | tr '\n' ' ')

# shellcheck disable=SC2086
$CXX -o "$DIR/poc-b.com" "$DIR/out_cosmo.o" "$DIR/knshim_misc.o" "$DIR/knshim_emutls.o" \
  "$DIR/knshim_wraps.o" "$DIR/knshim_const.o" "$DIR/knshim_gnucxx.o" \
  -Wl,--gc-sections $UFLAGS "$@"

cp "$DIR/poc-b.com" "$DIR/poc-b-elf"
"$COSMO/bin/assimilate" -x -f "$DIR/poc-b-elf"
ls -la "$DIR/poc-b.com"
