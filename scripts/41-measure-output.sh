#!/usr/bin/env bash
# M5: measure the objects that actually ship — out_cosmo.o for both arches,
# i.e. the clang-recompiled (and objcopy-redirected) code that goes into the
# final APEs. This is the after-side evidence for walls #1 (TLS) and #6
# (reserved registers / red zone), and the import census the shim layer must
# cover. Run AFTER 30-path-b-build.sh and 31-fat-build.sh.
#
# With --with-baseline it also reproduces the BEFORE numbers by recompiling
# the unpatched IR without the fixes (slow: two extra -O2 codegen runs):
#   x86_64 without -femulated-tls          -> the %fs count of wall #1
#   aarch64 without the target-features patch -> the x28 count of wall #6
# Appends to reports/measurements.md.
set -euo pipefail
source "$(dirname "$0")/env.sh"

LLVM=/usr/lib/llvm-19/bin
X86O="$BUILD_DIR/pathb/out_cosmo.o"
ARMO="$BUILD_DIR/arm64/out_cosmo.o"
R="$WORKSPACE/reports"
S=$(mktemp -d)
trap 'rm -rf "$S"' EXIT

undef() { "$LLVM/llvm-nm" -u "$1" 2>/dev/null | awk '$1=="U" {print $2}' | sort -u; }

{
  echo
  echo "## M5 — shipped-object scan: out_cosmo.o ($(date -u +%F))"
  echo
  echo "### x86_64 leg ($X86O)"
  "$LLVM/llvm-objdump" -d "$X86O" > "$S/x86.dis"
  echo "- \`%fs:\` segment-prefixed instructions: $(grep -c '%fs:' "$S/x86.dis" || true)"
  echo "- calls to __tls_get_addr: $(grep -c '__tls_get_addr' "$S/x86.dis" || true)"
  echo "- stores below %rsp (red-zone heuristic): $(grep -cE 'mov[a-z]*\s+[^,]+,\s*-0x[0-9a-f]+\(%rsp\)' "$S/x86.dis" || true)"
  undef "$X86O" > "$S/x86.undef"
  echo "- undefined symbols: $(wc -l < "$S/x86.undef")"
  echo "- libc-translation surface (post-objcopy knshim_* redirects visible):"
  echo '```'
  grep -E '^(knshim_|mmap$|munmap$|open$|close$|read$|write$|sleep$|nanosleep$|clock_|usleep$)' "$S/x86.undef" || true
  echo '```'
  echo
  echo "### aarch64 leg ($ARMO)"
  "$LLVM/llvm-objdump" -d "$ARMO" > "$S/arm.dis"
  echo "- uses of x28 (cosmo's reserved TLS register): $(grep -ow 'x28' "$S/arm.dis" | wc -l)"
  echo "- uses of x18 (cosmo's reserved platform register): $(grep -ow 'x18' "$S/arm.dis" | wc -l)"
  undef "$ARMO" > "$S/arm.undef"
  echo "- undefined symbols: $(wc -l < "$S/arm.undef")"
  echo "- import-surface diff vs the x86_64 leg:"
  echo '```'
  if cmp -s "$S/x86.undef" "$S/arm.undef"; then
    echo "(identical)"
  else
    { diff "$S/x86.undef" "$S/arm.undef" || true; } | grep '^[<>]'
  fi
  echo '```'
} >> "$R/measurements.md"

if [ "${1:-}" = "--with-baseline" ]; then
  # Unpatched textual IR (the .bc -> .ll hop output, before the sed/python
  # patches of 30/31). The x86 one is left in pathb/tmp by an earlier run;
  # regenerate anything missing with Kotlin's own clang in the container.
  X86LL="$BUILD_DIR/pathb/tmp/out.ll"
  ARMLL="$BUILD_DIR/arm64/tmp/out.unpatched.ll"
  if [ ! -f "$X86LL" ]; then
    docker exec "$KNC_CONTAINER" \
      /root/.konan/dependencies/llvm-19-x86_64-linux-essentials-109/bin/clang-19 \
      -S -emit-llvm -o /build/pathb/tmp/out.ll -x ir /build/pathb/tmp/out.bc
  fi
  if [ ! -f "$ARMLL" ]; then
    docker exec "$KNC_CONTAINER" bash -c '
      bc=/build/arm64/out.bc; [ -f "$bc" ] || bc=/build/arm64/tmp/out.bc
      mkdir -p /build/arm64/tmp
      /root/.konan/dependencies/llvm-19-x86_64-linux-essentials-109/bin/clang-19 \
        -S -emit-llvm -o /build/arm64/tmp/out.unpatched.ll -x ir "$bc"'
  fi

  {
    echo
    echo "### M5-baseline — the BEFORE numbers, reproduced from unpatched IR"
    echo "- x86_64, same flags as 30-path-b-build.sh but WITHOUT -femulated-tls:"
    "$LLVM/clang" -c -O2 --target=x86_64-unknown-linux-gnu -fno-pie \
      -o "$S/x86.notls.o" "$X86LL"
    "$LLVM/llvm-objdump" -d "$S/x86.notls.o" > "$S/x86.notls.dis"
    echo "  - \`%fs:\` instructions: $(grep -c '%fs:' "$S/x86.notls.dis" || true)  (wall #1's crash source; 0 in the shipped object)"
    echo "- aarch64, 31-fat-build.sh's flags (incl. -ffixed-x28) but WITHOUT the"
    echo "  +reserve-x18,+reserve-x28 target-features patch:"
    "$LLVM/clang" -c -O2 --target=aarch64-unknown-linux-gnu \
      -femulated-tls -ffixed-x18 -ffixed-x28 -fsigned-char -fno-pie \
      -o "$S/arm.nores.o" "$ARMLL"
    "$LLVM/llvm-objdump" -d "$S/arm.nores.o" > "$S/arm.nores.dis"
    echo "  - uses of x28 DESPITE -ffixed-x28: $(grep -ow 'x28' "$S/arm.nores.dis" | wc -l)  (wall #6: IR attributes override the flag; 0 in the shipped object)"
  } >> "$R/measurements.md"
fi

echo "done. M5 appended to $R/measurements.md"
