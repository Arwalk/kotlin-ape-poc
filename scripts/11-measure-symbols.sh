#!/usr/bin/env bash
# M-series measurements: quantify exactly what the Kotlin/Native output needs
# from the C world, and how much of it cosmopolitan can satisfy.
# Inputs:  $BUILD_DIR/patha/libpoc.a   (glibc-flavored static lib)
#          $BUILD_DIR/pathb/tmp/out.bc (whole-program LLVM 19 module)
# Outputs: reports/symbols.csv, reports/measurements.md
set -euo pipefail
source "$(dirname "$0")/env.sh"

LLVM=/usr/lib/llvm-19/bin
A="$BUILD_DIR/patha/libpoc.a"
BC="$BUILD_DIR/pathb/tmp/out.bc"
R="$WORKSPACE/reports"
S=$(mktemp -d)
trap 'rm -rf "$S"' EXIT

# --- cosmo defined-symbol sets ---------------------------------------------
NMC="$COSMO/bin/x86_64-linux-cosmo-nm"
"$NMC" --defined-only "$COSMO/x86_64-linux-cosmo/lib/libcosmo.a" 2>/dev/null \
  | awk '$2 ~ /[TWDBSiV]/ {print $3}' | sort -u > "$S/cosmo.def"
"$NMC" --defined-only "$COSMO/x86_64-linux-cosmo/lib/libcxx.a" 2>/dev/null \
  | awk '$2 ~ /[TWDBSiV]/ {print $3}' | sort -u > "$S/cxx.def"

# --- M1: archive census -----------------------------------------------------
{
  echo "# M-series measurements ($(date -u +%F))"
  echo
  echo "## M1 — libpoc.a member census"
  echo '```'
  ar t "$A" | head -20
  n=$(ar t "$A" | wc -l); echo "... total members: $n"
  echo '```'
} > "$R/measurements.md"

# --- M2: undefined-symbol inventory ----------------------------------------
# Keep only real "<U|w> <symbol>" lines: llvm-nm's output also contains blank
# lines and the archive-member header ("libpoc.a.o:"), which must not be
# counted. Keep BOTH strong (U) and weak (w) undefineds — the weak ones are
# the gthread references of wall #2 and belong in the census.
"$LLVM/llvm-nm" -u "$A" 2>/dev/null | awk 'NF==2 {print $1","$2}' | sort -u -t, -k2 > "$S/undef.txt"

classify() {
  case "$1" in
    __xstat*|__fxstat*|__lxstat*|__*_chk|__libc_*|__tls_get_addr|__ctype_*|__sched_*|__res_*|secure_getenv|gnu_get_libc_*) echo glibc-only;;
    pthread_*) echo pthread;;
    _Z*|__cxa_*|__gxx_*|_Unwind_*|__dynamic_cast*|operator*) echo c++;;
    Kotlin_*|Konan_*|kfun:*|_kotlin*) echo kotlin-internal;;
    *) echo libc;;
  esac
}

echo "symbol,bucket,in_libcosmo,in_libcxx,weak" > "$R/symbols.csv"
while IFS=, read -r kind sym; do
  b=$(classify "$sym")
  c1=$(grep -qxF "$sym" "$S/cosmo.def" && echo yes || echo no)
  c2=$(grep -qxF "$sym" "$S/cxx.def" && echo yes || echo no)
  w=$([ "$kind" = "w" ] && echo yes || echo no)
  echo "$sym,$b,$c1,$c2,$w"
done < "$S/undef.txt" >> "$R/symbols.csv"

{
  echo
  echo "## M2 — undefined-symbol inventory (libpoc.a)"
  total=$(wc -l < "$S/undef.txt")
  echo "- total undefined: $total"
  echo "- of which weak (the wall-#2 gthread references): $(awk -F, 'NR>1 && $5=="yes"' "$R/symbols.csv" | wc -l)"
  echo "- by bucket / satisfiability:"
  echo '```'
  awk -F, 'NR>1 {b[$2]++; if ($3=="yes" || $4=="yes") ok[$2]++} END {for (k in b) printf "%-16s %4d total, %4d satisfied by cosmo libs, %4d unresolved\n", k, b[k], ok[k], b[k]-ok[k]}' "$R/symbols.csv"
  echo '```'
  echo "- unresolved list (needs shim/stub):"
  echo '```'
  awk -F, 'NR>1 && $3=="no" && $4=="no" {print $2"  "$1}' "$R/symbols.csv" | sort
  echo '```'
} >> "$R/measurements.md"

# --- M3: TLS + red-zone scan of machine code -------------------------------
{
  echo
  echo "## M3 — machine-code scan (libpoc.a, x86_64)"
  "$LLVM/llvm-objdump" -d "$A" > "$S/dis.txt" 2>/dev/null || true
  fsrefs=$(grep -c '%fs:' "$S/dis.txt" || true)
  tlscalls=$(grep -c '__tls_get_addr' "$S/dis.txt" || true)
  redzone=$(grep -cE 'mov[a-z]*\s+[^,]+,\s*-0x[0-9a-f]+\(%rsp\)' "$S/dis.txt" || true)
  echo "- \`%fs:\` segment-prefixed instructions: $fsrefs"
  echo "- calls to __tls_get_addr in code: $tlscalls"
  echo "- stores below %rsp (red-zone heuristic): $redzone"
} >> "$R/measurements.md"

# --- M4: out.bc module inspection ------------------------------------------
{
  echo
  echo "## M4 — out.bc (whole-program LLVM module)"
  ls -la "$BC" | awk '{print "- size: "$5" bytes"}'
  # Kotlin's LLVM-19 fork writes bitcode that stock llvm-dis rejects
  # ("Invalid record"); fall back to the fork's own clang in the container.
  if ! "$LLVM/llvm-dis" -o "$S/out.ll" "$BC" 2>/dev/null; then
    docker exec "$KNC_CONTAINER" \
      /root/.konan/dependencies/llvm-19-x86_64-linux-essentials-109/bin/clang-19 \
      -S -emit-llvm -o /build/pathb/tmp/out.m4.ll -x ir /build/pathb/tmp/out.bc 2>/dev/null
    cp "$BUILD_DIR/pathb/tmp/out.m4.ll" "$S/out.ll"
    docker exec "$KNC_CONTAINER" rm -f /build/pathb/tmp/out.m4.ll
  fi
  grep -m1 'target datalayout' "$S/out.ll" | sed 's/^/- /'
  grep -m1 'target triple' "$S/out.ll" | sed 's/^/- /'
  echo "- thread_local variables by model:"
  echo '```'
  grep -oE 'thread_local(\([a-z]+\))?' "$S/out.ll" | sort | uniq -c
  echo '```'
  echo "- personality functions:"
  echo '```'
  grep -oE 'personality ptr @[A-Za-z0-9_]+' "$S/out.ll" | sort | uniq -c
  echo '```'
  echo "- module-level undefined (declare-only) count:"
  grep -cE '^declare ' "$S/out.ll" | sed 's/^/  /'
  wc -l "$S/out.ll" | awk '{print "- out.ll lines: "$1}'
} >> "$R/measurements.md"

echo "done. See $R/measurements.md and $R/symbols.csv"
