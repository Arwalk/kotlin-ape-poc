# Lab journal — Kotlin/Native → Cosmopolitan APE

One entry per gate/milestone. This feeds the final README.

## Context

- Question: can Kotlin/Native output be linked with Cosmopolitan Libc into an Actually Portable Executable?
- Environment: aarch64 Ubuntu 26.04 sandbox (Apple Silicon host), no linux-aarch64 Kotlin/Native host compiler exists → Kotlin compilation runs x86_64-emulated (qemu binfmt + amd64 container). cosmocc runs natively (its binaries are fat APEs).
- Paths: A = direct link of glibc-flavored `-produce static` output; B = retarget the LLVM 19 bitcode (`out.bc`) through cosmo's Clang 19 (headline); C = rebuild the K/N runtime C++ with cosmoc++ (conditional).

## Entries

### 2026-07-26 — research complete, plan approved
- Cosmopolitan 4.0.2: not glibc-ABI-compatible by design (pthread_mutex_t ~56B vs 40B, custom 172B struct stat, runtime-resolved O_*/MAP_*/SIG* constants, no __xstat/__tls_get_addr/__cxa_thread_atexit_impl). Ships GCC 14 + Clang 19 + LLVM libc++; ld.bfd + ape.lds; apelink for fat binaries.
- Kotlin 2.3.21 chosen (LLVM 19 = cosmo's Clang 19). `-produce static` bundles runtime+stdlib (needs -lstdc++ -ldl -lm -lpthread at link); `-Xtemporary-files-dir` retains out.bc (whole-program LLVM module).
- Prior art: nothing for Kotlin+cosmo. Rust = custom target + std rebuilt from source, still Linux-only semantics due to baked constants. OCaml/Nim/CPython = runtime compiled from source with cosmocc.

### 2026-07-26 — Phase 0 complete (all gates green)
- cosmocc 4.0.2 at /opt/cosmocc; C and C++ hello APEs build and run natively on the aarch64 host.
- binfmt: tonistiigi/binfmt registration does NOT persist (namespaced); extracted its static qemu-x86_64,
  registered handler manually with PF flags → amd64 containers work.
- Persistent amd64 container `knc` (temurin 21, proxy CA imported, SerialGC+C1-only JVM flags).
- Kotlin/Native 2.3.21 at /opt/kotlin-native; deps pre-seeded in ~/.konan (LLVM lives under
  resources/llvm/19-x86_64-linux/ on the CDN — plain path 404s). `.extracted` marker accepted.
- G1: emulated konanc compiled hello.kt in 2m01s, hello.kexe runs (glibc ELF). No downloads attempted.
- KEY MEASUREMENTS (see reports/cosmocc-inventory.md):
  * cosmo pthread_mutex_t = 40B = glibc — identical! cond/rwlock smaller than glibc (fit).
    ONLY pthread_attr_t (64 vs 56) overflows → shim scope = attr family only.
  * __cxa_thread_atexit_impl EXISTS in cosmo 4.0.2. __xstat family, __tls_get_addr, _chk fortify absent.
  * cosmo's only real C++ runtime is LLVM libc++ (libstdc++.a is an 8-byte stub).
  * cosmo clang canonical flags captured (incl. -mno-tls-direct-seg-refs, -fno-pie, x28 reservation on arm64).

### 2026-07-26 — Phase 1+2: measurements, G4 pass, G5 debugging
- M2: libpoc.a = ONE merged object, only 101 undefined symbols. pthread 17/17 satisfiable
  (NO pthread_attr_* referenced at all — threads created with NULL attrs → attr-size hazard moot).
  C++ gap = 22 GNU libstdc++ internals (std::thread/condition_variable/chrono/list/rbtree/exception_ptr).
  glibc-only glue needed: __fxstat, isnan, dladdr, __pthread_key_create, get_nprocs (5 tiny functions).
- Bitcode: K/N's LLVM-19 fork writes bitcode other 19.x builds reject ("Invalid record") — but its own
  bundled clang 19.1.4 converts to textual IR fine; standard triple/datalayout. Ubuntu clang 19.1.7
  compiles that IR with cosmo-safe flags in ~2s (G4 PASS).
- Link closed after just 2 iterations: out_cosmo.o + 2 shim files + konan sysroot libstdc++.a
  → 795KB APE. Runs: APE self-load machinery all works (zipos, symtab, dlmalloc arenas).
- Crash #1: fs_base=0 at first Kotlin TLS access. Cosmo TLS = `movq %gs:0x30` (patched GCC, TEB-style);
  stock clang can't emit it → switched to -femulated-tls + hand-written __emutls_get_address over
  pthread keys (knshim_emutls.c). BONUS: TLS becomes OS-portable by construction.
- Crash #2: `call 0x0` in initRuntime — gthread WEAK pthread refs; ld.bfd doesn't extract archive
  members for weak refs → forced with -Wl,-u,<sym> for the whole weak set (incl. inside libstdc++.a
  members: pthread_cond_wait etc.).
- Current state: GC scheduler thread runs (10s condvar timer loop visible in --strace — cosmo condvars
  work with zero-initialized GNU-layout mutexes/condvars), main thread stuck in silent userspace spin
  during GC init handshake. Testing gc=stwms and gc=noop variants to isolate.

### 2026-07-26 — 🎉 GATE G5 PASSED: Kotlin/Native APE runs with full golden output
Root cause of the init deadlock (all GC modes): ThreadRegistry uses std::recursive_mutex.
GNU libstdc++ constructs it by storing glibc __kind=1 at mutex+16; cosmo keeps the mutex type
in a u64 _word at +8 where 1 means NORMAL and 2 means RECURSIVE → the mutex silently became
non-recursive and initRuntime self-deadlocked on its designed nested lock.
Diagnosed with a -Wl,--wrap lock logger (thread/mutex/caller addresses); pinned the mutex to
globalDataInstance+40 and callers to initRuntime+978/+1306 via the .dbg symbols; found the
constructor in out.ll to be 4 instructions (memset + store i32 1 @+48).
FIX: automated IR patch in 30-path-b-build.sh rewrites the store to cosmo's encoding
(store i64 2 @+40). Belt-and-suspenders: --wrap=pthread_mutexattr_settype/mutex_init translate
the glibc mutex-kind protocol for any runtime-constructed attr path.
RESULTS (all byte-identical to the glibc golden output, exit codes correct incl. exitProcess(42)):
- gc=noop, gc=stwms, and DEFAULT pmcs (concurrent parallel mark, multi-threaded: scheduler +
  GC thread + mark workers) all run to completion as APE binaries.
- Verified in the amd64 container AND on the aarch64 host via qemu-user on the assimilated ELF.
Binary: 803KB APE containing Kotlin program + K/N runtime + cosmo libc + shims.

### 2026-07-26 — Phase 4: hardening + verification + packaging complete
- Cross-OS hardening: measured the ACTUAL constant-taking libc imports — only mmap, open,
  clock_gettime. Added --wrap translators (identity on Linux — golden output unchanged ✓).
- Path A control experiment: konan's prebuilt objects link with the same shims, spawn threads,
  then deadlock on wall #4 (recursive mutex) — unfixable without IR access. Confirms the LLVM
  module is the right integration boundary.
- V1 format (MZqFpD ✓), V2 golden runs (container + host qemu ✓), exit codes ✓, dist/ packaged
  (kotlin-poc.com/.exe/.elf + SHA256SUMS + RUN-ON-MACOS.md), README written.
- Path C skipped: B succeeded and hardening covered the constants concern; noted as future work.

### 2026-07-26 — STRETCH ACHIEVED: fat APE (x86_64 + aarch64), runs natively on both
- Replaced the konan-sysroot libstdc++.a with knshim_gnucxx.cc: the 22 GNU-libstdc++-ABI
  symbols re-implemented on cosmo, declared in plain `namespace std` so mangling/Itanium
  ABI/vtable/typeinfo come out right (incl. non-trivial unique_ptr passing for
  thread::_M_start_thread). x86 leg regression: golden identical.
- aarch64 leg initially corrupted cosmo's TLS the moment Kotlin ran (garbage tids, phantom
  ENOSYS strace, "No active runtimes" assert). ROOT CAUSE: K/N IR functions carry baked
  "target-features" attributes which OVERRIDE -ffixed-x18/-ffixed-x28 during IR codegen —
  the object used x28 (cosmo's TLS register) 310 times. Fix: sed-inject
  +reserve-x18,+reserve-x28 into every target-features string → 0 uses → runs natively.
  Same class of fix applied to x86: inject `noredzone` into all attribute groups (baked
  attrs also override -mno-red-zone) for Windows-safety.
- konanc -target linux_arm64 needed one extra dep (qemu-aarch64-static, prefetched; note:
  container JVM egress doesn't work — everything must be pre-seeded, which we do anyway).
- apelink (invocation mirrored from cosmocc -v): x86 .com.dbg + aarch64 ELF → 1.9MB fat APE.
- VERIFIED: fat APE golden-identical natively on the aarch64 host (LINUX/ARM64 banner),
  in the amd64 container (LINUX/X64), exit codes correct. dist/ now ships the fat binary;
  it will run NATIVELY on the user's Apple Silicon Mac (ape-m1 loader), no Rosetta.

### 2026-07-26 — macOS field test #1: SIGBUS/SIGSEGV before output
User ran the fat APE on Apple Silicon: bus error, empty --strace (crash BEFORE cosmo's
tracer initializes → APE-loader phase or first crt instructions). Bisection results from
user: cosmo-hello ✓, pipeline-probe (same codegen flags + emutls + threads, no Kotlin) ✓.
So macOS + m1-loader + my pipeline fundamentals are fine; only the Kotlin binary fails.
ELF program headers of failing vs working legs are structurally identical (16K-aligned).
Learned: on Apple Silicon APE has NO arm64 Mach-O path — always the ape-m1 ELF loader
(assimilate refuses -m -a on the fat). Next kit shipped: kotlin-hello.com (full pipeline,
tiny program → size/content bisect), kotlin-arm-only.com (no fat composition), plus an
lldb-on-the-loader recipe to finally capture the faulting PC.

### 2026-07-27 — macOS root cause found and fixed: --wrap was link-global
gc-sections hypothesis disproven by user (nogc Kotlin crashed, gc-sections probe ran).
Re-examined the remaining delta: the -Wl,--wrap interposers. --wrap intercepts EVERY
caller of mmap/open/clock_gettime/pthread_mutex_init — including cosmopolitan's own
internals, whose arguments are cosmo-semantic (host-OS runtime constants), not glibc.
On Linux cosmo's values == glibc's, so the mistranslation was the identity (invisible);
on macOS (XNU values) my glibc→cosmo translator mangled cosmo's early fd-table mmap in
__init_fds/_extend (whose result is unchecked) → store to unmapped 0x6fe000004 → the
observed pre-strace SIGBUS/SIGSEGV. Also explains a latent Linux hazard: cosmo-internal
pthread_mutex_init(attr) calls were being reinterpreted through glibc semantics.
FIX: reverted to the plan's original scoped-interposition design — objcopy
--redefine-syms shim/redirect.map applied to the KOTLIN object only (mmap→knshim_mmap,
open, clock_gettime, mutexattr family, mutex_init); shims call the real cosmo functions
directly; all -Wl,--wrap flags removed. Full Linux regression green (x86 container, fat
native aarch64, fat in container). New artifacts shipped for macOS retest.
Lesson recorded as wall #8: symbol interposition must be caller-scoped, not link-global.

### 2026-07-27 — macOS VERIFIED ✅ (user hardware, Apple Silicon)
After the scoped-interposition fix, the user ran on their arm64 Mac:
- kotlin-hello.com: prints hello.
- kotlin-poc.com: FULL golden output natively (LINUX/ARM64 banner, args echo,
  features, exceptions, GC churn with 0 badSurvivors, chain=50).
- exit42 branch: exit code 42 correct.
One binary now verified on: Linux aarch64 (native), Linux x86_64 (container + qemu),
macOS arm64 (native, ape-m1 loader path). Windows x86_64 test next (user offered).

### 2026-07-27 — Windows x86_64 VERIFIED ✅ (user hardware) — three OSes, one binary
kotlin-poc.exe on Windows: FULL golden output (all CHECK lines identical, LINUX/X64
banner as expected). Multi-threaded GC, exceptions, emutls, noredzone codegen all
functioning through cosmo's WIN32 layer. Exit-code note: exit42 surfaced as 10752 =
42<<8 — cosmopolitan's documented Windows convention (wait-status encoding, low byte
= signal) so signals round-trip between cosmo processes; the value is correct, but
native Windows callers reading %ERRORLEVEL% see the shifted form (README caveat).
FINAL verified matrix for the same kotlin-poc bytes: Linux aarch64 native ✅,
Linux x86_64 ✅, macOS arm64 native ✅, Windows x86_64 ✅. The original question —
"can Kotlin/Native + cosmopolitan build cross-platform executables?" — is answered
affirmatively on real hardware across all three major OSes.

### 2026-07-30 — external review incorporated; hardened build FIELD RE-VERIFIED ✅
Two review passes folded in. Pass 1 (evidence): symbol census corrected to 99 (old
parser counted llvm-nm's blank line + member header; strict U-only filtering is also
wrong — it drops the 7 WEAK gthread refs; NF==2 keeps both), M5 added scanning the
SHIPPED out_cosmo.o (0 %fs / 0 x28 / 0 red-zone on both legs) with reproduced
baselines (1,231 %fs without emutls — exactly the wall-1 number; 320 x28 uses
despite -ffixed-x28), reproduce path made composable (10 builds both konanc targets,
30 finds out.bc in dir or tmp/), SHA256SUMS now covers every dist file, LICENSE (ISC).
Pass 2 (hardening): all IR patches now counted + post-codegen asserted on the object
(%fs==0, x28/x18==0); PROT_* pass-through backed by _Static_assert; O_NOCTTY
translated, dropped flags documented; join() null-id routed to __throw_system_error.
Best find: an abort tripwire in emutls teardown fired on EVERY normal exit — Kotlin's
runtime deinit reads a thread_local after the emutls key destructor (destructor order
within a round is unspecified). Old code silently handed it a fresh zeroed object.
Fix: grace round — destructor keeps the vector alive one extra round, late readers
see real values, next round reclaims. Condvar clock question answered from the IR:
the single timedwait site calls system_clock::now — gcc-8.3 converts all timed waits
to REALTIME deadlines, matching cosmo's default cond on every OS by construction.
Rebuilt binary (sha256 beafc736…eb5c1cc) FIELD RE-VERIFIED: macOS arm64 native ✅
(golden + exit 42), Windows x86_64 ✅ (golden + 10752 = 42<<8). dist/ promoted to
the hardened bytes; the verified matrix again matches the shipped artifacts exactly.
