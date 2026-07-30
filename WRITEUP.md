# Kotlin, Anywhere: Building Actually Portable Executables from Kotlin/Native

*A complete technical account of compiling Kotlin to a single binary that runs
natively on Linux, macOS, and Windows — with every wall hit along the way, and
how each one fell.*

---

## 1. Result

A single 1.9 MB file, `kotlin-poc.com`, built from ordinary Kotlin source, was
verified producing byte-identical output on:

| OS / architecture | Loader path | Verified on |
|---|---|---|
| Linux aarch64 | kernel ELF loader (assimilated) / APE shell header | build machine, native |
| Linux x86_64 | APE self-bootstrap | container + qemu-user |
| macOS arm64 (Apple Silicon) | `ape-m1` loader, **native — no Rosetta** | real MacBook |
| Windows x86_64 | the same bytes are a valid PE (`kotlin-poc.exe`) | real PC |

The program is not a toy hello-world: it exercises Kotlin's **default
multi-threaded concurrent garbage collector** under ~200 MB of allocation churn
with survivor verification, exception throwing/catching across several frames,
data classes, lambdas with captures, string manipulation, argv handling, and
`exitProcess()`. The binary contains the full Kotlin/Native runtime, the
program, cosmopolitan libc for two architectures, and a ~600-line shim layer.

**We found no prior instance of a Kotlin program delivered as an Actually
Portable Executable.** July 2026 searches — web and GitHub, the cosmopolitan
ecosystem's documented language ports and discussions (which surfaced the Rust,
OCaml, Nim, CPython, PHP and Lua prior art in §2.3), and JetBrains' YouTrack
(which surfaced KT-36871) — turned up nothing for Kotlin. A negative search
cannot be verified by a reader, so we state it as exactly that rather than as
a certainty. The technique used here — *retargeting the stock compiler's
whole-program LLVM module, with no compiler patches and no runtime rebuild* —
differs from every port we did find.

---

## 2. Background: the two technologies and why they don't naturally compose

### 2.1 Kotlin/Native

Kotlin/Native (`konanc`) compiles Kotlin to native code via LLVM. Its
compilation model has three properties that turned out to be decisive:

1. **Whole-program LLVM module.** The program, the Kotlin runtime (a C++
   codebase: memory manager, concurrent GC, exceptions, stdlib natives) and the
   Kotlin stdlib are all merged into *one* LLVM module before codegen. With
   `-Xtemporary-files-dir=DIR` the compiler leaves this module behind as
   `out.bc` (~1 MB for our program). There is exactly one object file in the
   final link; `-produce static` yields a `libX.a` with a **single member**.
2. **glibc-flavored frontend.** The runtime C++ was compiled against a
   glibc 2.19 (x86_64) / 2.25 (aarch64) sysroot with GNU libstdc++ headers.
   Struct layouts, constants, and libstdc++ ABI references are *baked into the
   bitcode*.
3. **Version alignment opportunity.** Kotlin 2.3.21 uses **LLVM 19** — the same
   major version as cosmopolitan 4.0.2's bundled clang (19.1.0-rc3). Kotlin 2.4
   moved to LLVM 21, which would have broken IR compatibility. Choosing 2.3.21
   was deliberate.

### 2.2 Cosmopolitan Libc and APE

Cosmopolitan (`cosmocc`, by Justine Tunney) makes C/C++ "build once, run
anywhere": one binary runs on Linux, macOS, Windows, and BSDs on both x86_64
and aarch64. Key mechanics that matter here:

- **The APE format** is a polyglot: the file starts with `MZqFpD…` which is
  simultaneously a DOS/PE header, a shell script, and carries embedded ELF.
  On Windows it *is* the `.exe`; on Unix the shell header bootstraps a loader;
  on Apple Silicon a small loader (`ape-m1.c`, compiled on first run by the
  system compiler) maps the embedded aarch64 ELF at its link base
  `0x800000000`.
- **Runtime OS personality.** Cosmo detects the OS at startup and issues that
  OS's raw syscalls. Consequently its `O_*`, `MAP_*`, `CLOCK_*`, `SIG*`
  constants are **not compile-time literals — they are runtime symbols** whose
  values are *the host OS's values*. This single design decision generates a
  whole category of foreign-code bugs that are **invisible on Linux** (where
  the values coincide with glibc's) and fatal elsewhere. It bit us twice
  (walls #5 and #8).
- **Its own ABI.** Cosmo is deliberately *not* glibc-ABI-compatible: custom
  `struct stat`, its own pthread type layouts, its own TLS conventions
  (`%gs:0x30` indirection on x86_64 — a Windows-TEB-compatible scheme emitted
  by a patched GCC; reserved register **x28** on aarch64, with **x18** also
  reserved), no `__xstat`-family, no `__tls_get_addr`, no fortify `_chk`
  functions.
- **Toolchain**: GCC 14.1.0 + clang 19.1.0-rc3 drivers, GNU ld.bfd with a special
  `ape.lds`, `apelink` to fuse per-arch links into one fat APE, `assimilate`
  to convert an APE in place into a plain native executable, and — crucially
  for debugging — **built-in `--strace` and `--ftrace` flags in every binary**.
- The only C++ runtime shipped is **LLVM libc++** (`libcxx.a`, 19 MB);
  `libstdc++.a` exists but is an 8-byte stub archive (as are `libpthread.a`,
  `libdl.a`, `libm.a` — so glibc-style link lines succeed as no-ops).

### 2.3 Prior art, and where this work sits

| Runtime | Approach | Cross-OS outcome |
|---|---|---|
| Rust ([ahgamut/rust-ape-example](https://github.com/ahgamut/rust-ape-example)) | custom rustc target, std rebuilt from source with cosmocc as driver | limited — compile-time-baked Linux constants left binaries effectively Linux-only |
| OCaml (esperanto), Nim, CPython, PHP, Lua | runtime compiled *from source* with cosmocc | yes |
| Go | architecturally blocked (libc-free runtime) | — |
| GraalVM native-image | open feature request (oracle/graal#8350), no known success | — |
| **Kotlin/Native (this work)** | **stock compiler's whole-program LLVM IR retargeted post-hoc + measured shim layer** | fat binary; Linux/macOS/Windows verified |

The from-source ports prove cosmo works when *everything* is compiled with its
headers. The Rust port proves a foreign compiler's output can be linked but
warns that baked constants poison cross-OS behavior. This work threads the
needle: keep the stock compiler unmodified, and fix the ABI at two distinct
levels — **codegen-level properties by recompiling the IR** (TLS model, red
zone, reserved registers), and **frontend-baked properties by a measured,
caller-scoped translation layer** (struct layouts, constant values, C++ ABI).

---

## 3. The key insight: intercept at the LLVM module boundary

Three integration levels were considered (and all three were eventually tried,
giving the comparison real evidence):

- **Path A — link Kotlin's compiled objects directly.** The konan-codegen'd
  object links against cosmo with the same shims, spawns threads, begins GC
  coordination — and then deadlocks (wall #4) and would fault on TLS on
  non-Linux OSes (wall #1). Neither is fixable without regenerating code:
  prebuilt objects are a dead end. *(Empirically demonstrated; see §6.)*
- **Path C — rebuild the Kotlin runtime C++ from source with cosmoc++.** The
  proven pattern from CPython/OCaml, and the eventual "correct-by-construction"
  end state — but a large engineering surface (build system archaeology,
  version pinning), and unnecessary once B worked. *(Not needed; kept as
  future work.)*
- **Path B — the one that works: take `out.bc` (the whole program+runtime as
  one LLVM module), convert it to textual IR, patch what must be patched,
  re-run codegen with cosmo-compatible flags, and link against cosmopolitan
  with shims.** Everything codegen-level becomes correct *by regeneration*;
  everything frontend-baked is bridged by a shim layer whose exact required
  surface was *measured, not guessed* (§5).

One nonobvious detail made Path B viable at all: **Kotlin's LLVM 19 fork
writes bitcode that other 19.x builds reject** (`error: Invalid record` from
both Ubuntu clang 19.1.7 and cosmo's clang 19.1.0-rc3). Its *own* bundled clang
19.1.4 reads it fine — and **textual IR is portable where bitcode is not**.
Hence the `.bc → .ll` hop through Kotlin's own clang, after which any clang 19
can compile it.

---

## 4. The pipeline

```
 src/kotlin/main.kt
        │  konanc -target linux_x64 / linux_arm64   (Kotlin 2.3.21, emulated x86_64 JVM)
        ▼
     out.bc            whole-program LLVM module (program + runtime + stdlib)
        │  Kotlin's own clang-19: -S -emit-llvm -x ir     (fork bitcode → portable text)
        ▼
     out.ll            4.6 MB textual IR, triple x86_64/aarch64-unknown-linux-gnu
        │  patch 1: ThreadRegistry recursive-mutex constant        (wall #4)
        │  patch 2: inject noredzone into every attribute group     (wall #6, x86_64)
        │  patch 3: inject +reserve-x18,+reserve-x28 into every
        │           "target-features" string                        (wall #6, aarch64)
        ▼
        │  clang 19 (any build): -femulated-tls -fno-pie -O2
        │     x86_64:  -mno-red-zone -mno-tls-direct-seg-refs -fpatchable-function-entry=18,16
        │     aarch64: -ffixed-x18 -ffixed-x28 -fsigned-char -fpatchable-function-entry=7,6
        ▼
   out_cosmo.o         cosmo-safe machine code
        │  objcopy --redefine-syms shim/redirect.map               (wall #8:
        │     mmap→knshim_mmap, open→…, clock_gettime→…,            caller-scoped
        │     pthread_mutexattr_*→…, pthread_mutex_init→…)          interposition)
        ▼
        │  <arch>-unknown-cosmo-c++  out_cosmo.o
        │       shim/knshim_misc.o      (glibc-only glue: 4 measured symbols + companions)
        │       shim/knshim_emutls.o    (portable TLS runtime, wall #1)
        │       shim/knshim_wraps.o     (mutex-kind protocol, wall #4)
        │       shim/knshim_const.o     (Linux→cosmo constants, wall #5)
        │       shim/knshim_gnucxx.o    (22-symbol GNU libstdc++ ABI, wall #7)
        │       -Wl,--gc-sections  -Wl,-u,<each weak gthread symbol>  (wall #2)
        ▼
   per-arch APE  (x86_64 leg ~890 KB · aarch64 leg ELF)
        │  apelink -V -1 -l ape-x86_64.elf -l ape-aarch64.elf -M ape-m1.c
        ▼
   kotlin-poc.com      1.9 MB fat APE — Linux + macOS + Windows + BSDs, x86_64 + aarch64
```

Reproduction is scripted end-to-end (`scripts/01…90`); §9 describes the build
environment. Verification (§10) diffs every run against a golden output
captured from the ordinary glibc build of the same program.

---

## 5. Measure first: the ABI surface is small and knowable

Before writing any shim, the *entire* demand the Kotlin output places on the C
world was inventoried (`scripts/11-measure-symbols.sh`, results in
`reports/`). This step converted the project from folklore ("cosmo isn't
glibc-compatible, this can't work") into an engineering checklist:

**The whole program + runtime + stdlib has only 99 undefined symbols.**

| bucket | count | satisfied by cosmo as-is | needs work |
|---|---|---|---|
| plain libc | 34 | 31 | 3 tiny functions (`isnan`, `__pthread_key_create`, `dladdr`) |
| glibc-only | 2 | 0 | `__fxstat` (translate), `__tls_get_addr` (eliminated by codegen) |
| C++ ABI | 46 | 24 (Itanium-common: `__cxa_*`, `_Znwm`, personality) | 22 GNU libstdc++ internals |
| pthread | 17 | **17** | 0 |

(Seven of the 99 are referenced only *weakly* — the wall-#2 gthread set;
`reports/symbols.csv` carries a `weak` column for them. An earlier revision of
this census reported 101: the extra two rows were parser artifacts — llvm-nm's
blank line and the archive-member header — a bug in our own tooling that this
document's "measure, don't trust" rule eventually caught.)

Three findings de-risked everything:

1. **The pthread ABI problem largely doesn't exist.** Measured sizes:

   | type | cosmo | glibc x86_64 | verdict |
   |---|---|---|---|
   | `pthread_mutex_t` | 40 | 40 | identical — pass through |
   | `pthread_cond_t` | 32 | 48 | cosmo smaller — fits caller buffer |
   | `pthread_rwlock_t` | 16 | 56 | fits |
   | `pthread_attr_t` | 64 | 56 | **overflow hazard** — but the Kotlin runtime never references any `pthread_attr_*` symbol (threads are created with NULL attrs), so it's moot |
   | once / key / `pthread_t` | 4/4/8 | 4/4/8 | identical |

   (Research reports had claimed cosmo's mutex was ~56 bytes; measuring
   `sizeof` with the actual toolchain corrected this. **Measure; don't trust
   secondhand ABI claims.**)

2. **There is no ELF TLS problem to inherit** — Kotlin's code performs TLS via
   runtime calls, and the 19 `thread_local` IR variables can be lowered any way
   we choose at codegen (this became wall #1's solution).

3. The C++ gap is precisely **22 named symbols** — small enough to
   re-implement by hand (wall #7).

The constant-taking libc imports — the cross-OS danger zone — were similarly
enumerated, this time against the object that actually ships (`out_cosmo.o`;
`reports/measurements.md` M5): **only `mmap` and `open`** — the rest of the
leg's libc surface (`munmap`, `write`, `sleep`) takes no translatable
constants. The shim layer additionally carries a `clock_gettime` translator
behind a `redirect.map` entry, but M5 shows the Kotlin object never imports
it: all chrono/clock traffic goes through `knshim_gnucxx.cc`, which is
compiled against cosmo's own headers and is therefore correct by construction.
The translation layer needed to make the binary OS-correct is two functions.

---

## 6. The eight walls

Chronological, with the actual evidence. This order is also a debugging
methodology lesson: each wall was found by running, capturing a precise
signal, and fixing exactly what the signal said — not by speculative
hardening.

### Wall 1 — TLS: cosmo's x86_64 thread-locals are not where LLVM puts them

**Symptom.** First run: SIGSEGV. gdb (via qemu's gdbstub on the assimilated
ELF, using the `.com.dbg` symbols):

```
#0 0x447ba7 in Init_and_run_start ()      ← Kotlin runtime init entry
fs_base = 0
```

Our codegen had emitted standard Linux local-exec TLS — 1,231 `%fs:`-relative
instructions (reproduced in `reports/measurements.md` M5-baseline) — but cosmo
never sets up an FS segment. Disassembling what
cosmo's *own* compiler emits for a `__thread` variable revealed its scheme:

```asm
movq  %gs:0x30, %rdx          ; load TLS block pointer from a TEB-compatible slot
movl  (%rdx), %eax            ; ... then R_X86_64_TPOFF32 offsets
```

A patched GCC emits this; stock clang cannot.

**Fix.** Compile the IR with **`-femulated-tls`**, which turns every
thread-local access into a call to `__emutls_get_address()` — and implement
that function (70 lines, `shim/knshim_emutls.c`) over cosmo's pthread keys:
lazy per-variable index assignment, lazily grown per-thread slot vector, key
destructor frees at thread exit. After recompile: **0** `%fs:` instructions
(M5 scans the shipped object),
one new undefined symbol, and — the strategic bonus — Kotlin's TLS became
**segment-register-free and therefore portable to every OS by construction**.
On aarch64 the same choice sidesteps the TPIDR_EL0-vs-x28 conflict entirely.

### Wall 2 — weak gthread references silently link to address zero

**Symptom.** Next run: SIGSEGV at literal `call 0x0`:

```
lock cmpxchg %ecx,0x92a0d(%rip)   # globalDataInitState
call   0x0                         ← linked-to-nothing
```

**Cause.** GNU libstdc++'s inline "are threads active?" machinery (baked into
the Kotlin bitcode, and present in libstdc++ archive members) references
`pthread_*`/`sched_yield` as **weak undefined** symbols. GNU ld.bfd does not
extract archive members to satisfy *weak* references — they silently resolve
to 0. `sched_yield` (referenced *only* weakly) became `call 0x0`; one round
later the same disease appeared one layer deeper (`pthread_cond_wait`
referenced weakly from inside `condition_variable.o`).

**Fix.** Enumerate every weak `pthread_*`/`sched_*` reference in the Kotlin
object with `llvm-nm` and force extraction with `-Wl,-u,<symbol>` — generated
automatically in the build script, so the set tracks the input. (Once
`knshim_gnucxx.cc` replaced the prebuilt `libstdc++.a` in wall #7,
`out_cosmo.o` became the only link input with weak gthread references.)

### Wall 3 — four glibc-only symbols

The measured undefined set (M2) contains four glibc-isms cosmo lacks.
Old-glibc sysroots route `fstat()` through `__fxstat(ver, fd, buf)`; cosmo has
no such symbol, and its `struct stat` is a custom cross-OS layout, so
`shim/knshim_misc.c` provides `__fxstat` with field-by-field translation into
the glibc layout (declared by hand, per-arch, in `shim/glibc_abi.h` — glibc's
x86_64 and aarch64 `struct stat` differ). Plus three one-liners: function-form
`isnan` (glibc exports a real function; cosmo only has the macro),
`__pthread_key_create` (glibc-internal alias used by gthread), and a fail-soft
`dladdr` stub (no dynamic linker in a static APE; Kotlin stack traces degrade
to raw addresses). The shim file also carries defensive companions outside the
measured set — `__xstat`/`__lxstat` (the path-form stat wrappers),
`__isnan`, and `get_nprocs` (now unreferenced: `hardware_concurrency` is
implemented directly in `knshim_gnucxx.cc` on `sysconf`).

With walls 1–3 handled, **the link closed after just two iterations** and the
APE booted far enough to exercise cosmo's self-load machinery (zipos, symbol
table, dlmalloc arenas) — and then hung.

### Wall 4 — the constant-ABI clash: a recursive mutex that silently isn't

*The most instructive bug of the project.*

**Symptom.** All GC modes (`pmcs` default, `stwms`, `noop`) hang before any
output. Cosmo's built-in `--strace` showed a *healthy* GC scheduler thread
doing 10-second condvar timedwaits — and the main thread silent. Its built-in
`--ftrace` (function tracing, enabled by compiling with
`-fpatchable-function-entry`) showed main's last act: a `pthread_mutex_lock`
that never returns, at t≈12 ms.

**Diagnosis.** A temporary link with `-Wl,--wrap` diagnostic loggers around
lock/unlock/wait/create printed thread, mutex address, and caller:

```
[4c1e40] lock   0x4c2708 from 0x435922   → locked rc=0
[4c1e40] lock   0x4c2708 from 0x435a6a   → BLOCKS FOREVER
```

Same thread, same mutex, no unlock between: a **self-deadlock on a mutex that
is supposed to be recursive**. `gdb info symbol` mapped `0x4c2708` to
`globalDataInstance+40` and both callers into `initRuntime()`. The Kotlin
source (`kotlin-native/runtime/src/mm/cpp/ThreadRegistry.hpp`) declares:

```cpp
using Mutex = std::recursive_mutex;
```

And the constant tables:

| kind | glibc | cosmo |
|---|---|---|
| NORMAL / DEFAULT | 0 | 1 / 0 |
| **RECURSIVE** | **1** | **2** |
| ERRORCHECK | 2 | 3 |

GNU libstdc++ constructs a static-storage `std::recursive_mutex` not by
calling `pthread_mutexattr_settype` but by **storing the initializer bytes
directly** — and since `GlobalData` is placement-new'd, the store is inline
code in the constructor. In the whole 4.6 MB IR module, the culprit is four
instructions:

```llvm
define internal void @_ZN6kotlin2mm14ThreadRegistryC2Ev(ptr %0) {
  %2 = getelementptr inbounds i8, ptr %0, i64 16
  %3 = getelementptr inbounds i8, ptr %0, i64 48      ; mutex+16 = glibc __kind
  tail call void @llvm.memset(...(%2, i8 0, i64 56, ...)
  store i32 1, ptr %3, align 8                         ; glibc RECURSIVE
  ret void
}
```

Cosmo's `pthread_mutex_t` keeps its type in a `u64 _word` at offset **8**
(and its live futex word at offset 16 — exactly where glibc's `__kind` is,
which is why a runtime fingerprint-based fix would race). Cosmo read glibc's
`1` at the wrong offset as garbage/NORMAL → the design-legal nested lock in
`initRuntime` deadlocked.

**Fix.** An automated IR patch (checked, single-match, fails loudly if the
pattern drifts) rewrites the constructor to cosmo's encoding:

```llvm
  %3 = getelementptr inbounds i8, ptr %0, i64 40      ; cosmo _word
  store i64 2, ptr %3, align 8                         ; cosmo RECURSIVE
```

plus translators for the *dynamic* attr protocol (`pthread_mutexattr_settype`
etc.) for any runtime-constructed mutex. **First full golden output followed
immediately, in all three GC modes** — concurrent multi-threaded GC included.

### Wall 5 — runtime-resolved constants at the syscall boundary

Cosmo's `O_*`/`MAP_*`/`CLOCK_*` are runtime symbols holding *host-OS* values;
glibc-compiled code passes hardcoded Linux values. On Linux they coincide —
which is precisely why the Rust prior art ended up Linux-only without noticing.
The measured surface (§5) is three functions; `shim/knshim_const.c` translates
Linux→cosmo bit-by-bit for `mmap` flags, `open` flags, and `clock_gettime`
ids. On Linux the translation is the identity (golden output unchanged proved
no regression); on macOS/Windows it is what makes those calls correct.

### Wall 6 — the IR's own attributes override your codegen flags

**Symptom (aarch64 leg).** The freshly built arm64 binary corrupted *cosmo's
own* TLS the instant Kotlin code ran: garbage thread ids
(`tid#18446744073709551615` = −1), spurious strace output with phantom
`ENOSYS`, then a bogus "No active runtimes allowed" assert — while a probe
program built with the *same flags* ran perfectly.

**Cause.** `llvm-objdump` counted **320 uses of x28** — cosmo's reserved
aarch64 TLS register — despite `-ffixed-x28` on the command line (the count is
reproduced from unpatched IR in `reports/measurements.md` M5-baseline). Kotlin's IR
functions carry their own baked attribute lists:

```llvm
"target-features"="+fp-armv8,+neon,+v8a,-fmv"
```

and for IR input, **function-level attributes override the TargetMachine
settings derived from command-line flags**. The same mechanism silently
nullifies `-mno-red-zone` on x86_64 (red zone is the `noredzone` *function
attribute*).

**Fix.** Two automated text patches before codegen: inject
`+reserve-x18,+reserve-x28,` into every `"target-features"` string (aarch64)
and `noredzone` into every attribute group (x86_64). After the patch: **0**
x28 uses and **0** red-zone stores in the shipped objects (measured in M5);
the arm64 leg ran natively, and `apelink` fused the fat binary that
runs on both architectures. This is a generalizable LLVM gotcha for anyone
consuming another compiler's IR.

### Wall 7 — a 250-line GNU-libstdc++-ABI compatibility library

The 22 unresolved C++ symbols (`std::condition_variable` ctor/dtor/wait/
notify, `std::thread::_M_start_thread`/`join`/`hardware_concurrency` +
`_State` vtable/typeinfo, `std::chrono::_V2::{steady,system}_clock::now`,
`_List_node_base::{_M_hook,_M_unhook,_M_transfer}`, `_Rb_tree_increment`,
`_Prime_rehash_policy::_M_need_rehash`, `exception_ptr` copy/dtor +
`rethrow_exception`, `__throw_system_error`, `__throw_bad_function_call`)
were first satisfied by linking the konan sysroot's prebuilt gcc-8.3
`libstdc++.a` — which worked on x86_64 but is **unusable on aarch64: code
compiled without `-ffixed-x18` clobbers cosmo's reserved platform register**
(the same failure signature as wall 6, from library code this time).

The durable fix is `shim/knshim_gnucxx.cc`: the 22 symbols re-implemented on
cosmo primitives, **declared as natural C++ in plain `namespace std`** — no
inline version namespace — so the GNU mangled names, the Itanium calling
conventions, and `_State`'s vtable/typeinfo all come out exactly right with
zero assembler tricks. Two ABI subtleties worth study:

- The stand-in `unique_ptr` is given an empty user-provided destructor purely
  to be *non-trivially destructible*, because Itanium passes non-trivial
  class arguments **indirectly**; a trivial stand-in would receive
  `_M_start_thread`'s argument in the wrong form.
- `thread::_State` is declared with its virtual destructor and pure virtual
  `_M_run()` and simply *defined* — the compiler then emits the D2/D1/D0
  destructors, vtable, and `_ZTINSt6thread6_StateE` typeinfo that Kotlin's
  derived `_State_impl` (inlined in the bitcode) expects. (Typeinfo emission
  requires *not* compiling this one TU with `-fno-rtti`.)

This also removed the last prebuilt-glibc archive from the link: every byte of
the final binary is now generated by this pipeline or by cosmo's toolchain.

### Wall 8 — interposition must be caller-scoped (the macOS field bug)

**Symptom.** Everything golden on Linux; on the user's MacBook: `bus error`,
and `--strace` produced an **empty file** — death before cosmo's tracer
initializes. Field bisection (all binaries shipped in `dist/`):

| test on the Mac | result |
|---|---|
| plain cosmocc hello (fat) | ✅ |
| pipeline probe: same codegen flags + emutls + threads, no Kotlin | ✅ |
| Kotlin hello / full PoC / single-arch / without `--gc-sections` | 💥 all crash identically |

(The gc-sections hypothesis was explicitly disproven by a counter-pair:
Kotlin-without-gc-sections still crashed; probe-with-gc-sections ran. Negative
results were as valuable as positive ones here.)

The decisive capture used a technique worth remembering: cosmocc ships the
Apple-Silicon loader *source* (`ape-m1.c`), so the user compiled it with the
system compiler and ran it **under lldb**:

```
* stop reason = EXC_BAD_ACCESS (code=1, address=0x6fe000004)
    frame #0: 0x0000000800001a84
    x1 = 0x00000006fe000000
->  0x800001a84: str  wzr, [x1, #0x4]
```

Since the APE's arm64 ELF links at base `0x800000000`, the PC maps directly to
our symbols: `__init_fds+108` — inside **cosmopolitan's own startup** —
storing into `kMemtrackFdsStart = 0x6fe000000`, cosmo's fixed-address file
descriptor table, whose `_extend()` growth call's result is unchecked. The
mapping had failed. Why only in Kotlin binaries?

Because the constant-translation shims (wall 5) were attached with
`-Wl,--wrap=mmap` — and **`--wrap` is link-global: it also rerouted
cosmopolitan's internal `mmap` calls** through a translator that assumes
glibc-valued arguments. Cosmo internals pass cosmo's runtime constants — i.e.
*the host OS's values*. On Linux those equal glibc's, so the mistranslation
was the identity and invisible. On macOS, XNU's `MAP_ANONYMOUS`/`MAP_FIXED`
values got reinterpreted as glibc bits, the fd-table mmap failed, and the
first store faulted. (The same flaw was silently mistranslating
cosmo-internal `pthread_mutex_init` attrs on Linux — a live grenade.)

**Fix.** Return to caller-scoped interposition:
`objcopy --redefine-syms shim/redirect.map` renames the seven symbols **inside
the Kotlin object only** (`mmap→knshim_mmap`, …); shims call the real cosmo
functions; every `--wrap` removed. Next field test: full golden output on the
Mac — natively, no Rosetta — and subsequently on Windows.

---

## 7. The fat binary and the aarch64 leg

Folklore said the aarch64 half was blocked: cosmo requires every instruction
to respect x18/x28 reservations, and Kotlin's compiler knows nothing of them.
The pipeline dissolves this: reservations are stock LLVM features injectable
at IR level (wall 6), and emulated TLS (wall 1) removes the TLS-register
question entirely. The aarch64 leg is produced by the same five stages with
arm-specific flags, linked by `aarch64-unknown-cosmo-c++`, and fused:

```
apelink -V -1 -l ape-x86_64.elf -l ape-aarch64.elf -M ape-m1.c \
        -o kotlin-poc.com  <x86 leg .com.dbg>  <aarch64 leg ELF>
```

The result runs natively on Apple Silicon (via `ape-m1`) and on arm64 Linux —
where, pleasingly, `Platform.cpuArchitecture` honestly reports `ARM64` while
`osFamily` says `LINUX` everywhere (it's a compile-time constant of the
Kotlin target; the *behavior* underneath is translated per-OS by cosmo).

Windows note: exit codes surface in cosmo's wait-status convention
(`status << 8`; our `exitProcess(42)` reads as 10752 in `%ERRORLEVEL%`) so
that signal information can round-trip between cosmo processes — correct, but
an interop caveat for native Windows callers.

---

## 8. What the debugging toolbox was

Every wall fell to a *specific* instrument; collectively they are the
methodology this writeup wants to teach:

1. **Golden output.** The ordinary glibc `.kexe` build defines truth; every
   variant diffs against it (one normalization: the arch token in the banner).
2. **Cosmo's built-in `--strace`/`--ftrace`.** Free syscall and function
   tracing in every binary, on every OS — `--ftrace` requires compiling with
   `-fpatchable-function-entry`, which the pipeline does. An *empty* strace is
   itself a signal (death before tracer init → loader/early-crt).
3. **qemu gdbstub + `.com.dbg`.** `qemu-x86_64 -g PORT assimilated-elf` with
   `gdb-multiarch` on the debug companion gave symbolized backtraces
   (`fs_base = 0` came from here).
4. **`-Wl,--wrap` diagnostic loggers** — printing thread/mutex/caller for the
   lock protocol. (Fine as a *diagnostic*; wall 8 is about why it must never
   ship.)
5. **`llvm-nm`/`llvm-objdump` censuses** — undefined-symbol buckets, weak-ref
   lists, `%fs:` and x28 instruction counts. Cheap, decisive.
6. **Field bisection binaries + lldb on the APE loader** — pre-built
   hypothesis-isolating artifacts for a tester who is not the developer, and
   the `cc ape-m1.c && lldb -- ./ape-m1 prog.com` trick for native macOS
   backtraces of an APE. The fixed link base makes remote addresses directly
   mappable to local symbols.
7. **Honest hypothesis testing** — the gc-sections theory was tested from both
   sides and *disproven* in one round-trip; the disproof pointed straight at
   the real culprit (the only remaining delta: `--wrap`).

---

## 9. Build environment (and its own obstacles)

The build ran on an **aarch64 Linux sandbox** — hostile territory, since
JetBrains ships no linux-aarch64 Kotlin/Native host compiler (KT-36871, open
since 2019) and konanc's LLVM backend loads in-process via JNI (x86_64 `.so`).
Solved with full-system pragmatism:

- **qemu-x86_64 binfmt** registered manually (the standard
  `tonistiigi/binfmt --install amd64` does not persist here — binfmt_misc is
  namespaced; the static qemu binary was extracted from that image and
  registered with `PF` flags), then a persistent **amd64 Ubuntu container with
  Temurin 21** runs konanc — a JVM under qemu compiles our program in ~2
  minutes with `-XX:+UseSerialGC -XX:TieredStopAtLevel=1`.
- **All konan dependencies pre-seeded** into `~/.konan` (the container JVM has
  no working egress): the gcc-8.3/glibc sysroots, LLVM 19 (note: on the CDN,
  LLVM lives under `resources/llvm/<v>-<arch>-<os>/`, the flat path 404s), and
  a `.extracted` marker file. `konanc -target linux_arm64` needs one extra dep
  (`qemu-aarch64-static-…`).
- **cosmocc runs natively** on the arm host — its tools are themselves fat
  APEs — so all measurement, linking, and apelink work at native speed.
  Ubuntu's `llvm-19` provides native `llvm-dis`/`clang` for IR work.

Everything is captured in `scripts/01-…` through `scripts/90-…`; on an
ordinary x86_64 Linux box the emulation layers simply drop out.

---

## 10. Verification

- **V1 format**: first bytes `4D 5A 71 46 70 44` (`MZqFpD`); `assimilate`
  converts a copy to a plain ELF that runs standalone (proves payload
  independence from the APE loader).
- **V2 execution**: golden-diff runs on: amd64 container, native aarch64 host,
  qemu-user on the assimilated ELF, user's macOS arm64, user's Windows
  x86_64. Exit-code branch (`exit42`) checked everywhere (Windows modulo the
  `<<8` convention).
- **V3**: syscall-trace spot checks via `--strace` on Linux and macOS.
- Regression discipline: every fix re-ran the *full* matrix available at that
  time; the Linux golden runs proved the constant-translation layer is an
  exact identity at home.

---

## 11. Honest limitations

- BSDs and Intel macOS: engineered for, not yet executed.
- `Platform.osFamily` is baked to `LINUX` — a real "cosmo target" for the
  Kotlin compiler would want its own platform identity, plus honest
  `osFamily` at runtime.
- Stack traces show raw addresses (`dladdr` stubbed).
- `exception_ptr` copy/rethrow and `__throw_system_error` are fail-loud stubs
  (the measured binary cannot create a live `exception_ptr`; the throw helpers
  sit on effectively-fatal paths).
- File I/O beyond stdout has little mileage (translation exists for
  `open`/`stat`; untested in anger). Sockets, signals-as-API, and
  `platform.posix` interop were out of scope entirely.
- Performance was not measured; emulated TLS adds a call per thread-local
  access, and the concurrent GC's behavior on cosmo's WIN32 threading has seen
  one smoke test, not soak testing.
- Emulated-TLS teardown needs (and has) a grace round: instrumenting the
  teardown path with an abort tripwire showed that Kotlin's runtime deinit
  reads a `thread_local` *after* the emutls pthread-key destructor on every
  normal exit — key-destructor order within a round is unspecified. The
  destructor therefore keeps the per-thread slot vector alive for one extra
  destructor round instead of freeing immediately: same-round late readers
  see their real values (not a fresh zeroed object), and the next round
  reclaims (`shim/knshim_emutls.c`).
- Timed condvar waits ride on CLOCK_REALTIME by design, not accident: the
  gcc-8.3 libstdc++ code inlined in the bitcode converts every timed wait to a
  system_clock deadline (verified against the IR; see the analysis comment in
  `shim/knshim_gnucxx.cc`), which is what cosmo's default cond waits on — on
  every OS. The inherited wart (identical on stock glibc with gcc < 10): a
  wall-clock jump stretches or shortens in-flight waits, e.g. the GC
  scheduler's 10-second regular tick.
- The pipeline pins Kotlin 2.3.21 ↔ cosmo clang 19; a Kotlin/LLVM major bump
  requires re-validating the `.bc → .ll` hop and the IR patch patterns (all
  patches are checked and fail loudly on drift).

## 12. Future work

1. **Path C**: rebuild the Kotlin runtime C++ with cosmoc++ — constants
   correct by construction, native cosmo TLS, no shims; this pipeline then
   shrinks to program-side codegen only.
2. A proper **`-target cosmo`** in the Kotlin compiler (platform identity,
   `osFamily.COSMO`?, packaged toolchain) — the measured shim surface in this
   repo is effectively its specification.
3. CI harness running the golden matrix on real macOS/Windows/BSD runners.
4. Upstream conversations: the cosmo community (this is their first Kotlin
   sighting) and JetBrains (KT-36871 pain, LLVM-fork bitcode portability).

## 13. Artifact index

```
README.md                 quick reference: verdict, walls table, matrix, repro
WRITEUP.md                this document
notes/journal.md          chronological lab notebook (every gate, every fix)
reports/                  measured evidence: symbols.csv, measurements.md
                          (M1–M4 inputs, M5 shipped objects + reproduced
                          baselines), cosmocc-inventory.md
src/kotlin/main.kt        the PoC program (GC churn, exceptions, exit codes)
shim/                     glibc_abi.h, knshim_{misc,emutls,wraps,const}.c,
                          knshim_gnucxx.cc, redirect.map; knshim_lockdiag.c is
                          the wall-4 --wrap diagnostic logger (§8.4), never
                          linked into shipped binaries
launcher/                 Path A control experiment (§3) — kept as the
                          artifact of the disproven path; poc_api.h is
                          generated into patha/ by 10-build-kotlin.sh
scripts/01…90             reproducible pipeline (env → toolchains → build →
                          measure → per-arch legs → fat link → verify →
                          output-measure → dist)
tests/expected-output.txt golden output
dist/                     kotlin-poc.com/.exe (fat APE), arch variants,
                          debug/bisection binaries, ape-m1 + ape-m1.c,
                          SHA256SUMS over every shipped file. The headline
                          binaries are built from the review-hardened source
                          and were field re-verified on real macOS arm64 and
                          Windows x86_64 hardware on 2026-07-30 (see the
                          journal); dist is only ever refreshed after such a
                          field pass
LICENSE                   ISC
git log                   one commit per gate/fix — the history is part
                          of the documentation
```

**Versions**: Kotlin/Native 2.3.21 (LLVM 19; bundled clang 19.1.4) ·
cosmopolitan 4.0.2 (GCC 14.1.0, clang 19.1.0-rc3, `apelink`, `ape-m1`) ·
Ubuntu clang 19.1.7 for IR codegen · konan sysroots gcc-8.3.0 /
glibc 2.19 (x86_64), 2.25 (aarch64).

**Credits**: Justine Tunney (cosmopolitan, APE, the m1 loader, the built-in
tracers that made half this debugging possible) · Gautham Venkatasubramanian
(ahgamut — superconfigure, the Rust APE precedent whose Linux-only caveat
shaped this design) · JetBrains (Kotlin/Native's clean whole-program LLVM
module, without which none of this works) · and the field tester whose Mac
and Windows machines turned "engineered for" into "verified on".
