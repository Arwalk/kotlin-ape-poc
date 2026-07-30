# Kotlin/Native → Cosmopolitan: Actually Portable Executables from Kotlin

> **📖 For the complete technical account — background, methodology, all eight
> ABI walls with their evidence, the macOS field-debugging story, and the
> lessons for practitioners — see [WRITEUP.md](WRITEUP.md).** This README is
> the quick reference.

## Verdict

**Yes — it works.** This repo contains a working pipeline that compiles a real Kotlin
program (garbage collection under load, exceptions, data classes, lambdas, strings,
exit codes) into a single **fat Actually Portable Executable** via
[Cosmopolitan Libc](https://github.com/jart/cosmopolitan) — one 1.9 MB file containing
both x86_64 and aarch64 code:

```
$ file dist/kotlin-poc.com     # MZqFpD polyglot: PE + ELF + Mach-O + shell script in one file
$ ./dist/kotlin-poc.com        # on an arm64 host:
CHECK: kotlin-native 2.3.21 on LINUX/ARM64
CHECK: args=[]
CHECK: features point=Point(x=3, y=4) doubled=2+4+6 lambda=42 s=NILTOK
CHECK: exceptions caught=boom finally=yes npe-caught deep=deep
CHECK: gc garbageChecksum=20004900 survivors=50 badSurvivors=0 chain=50
CHECK: done
$ # the SAME file on an x86_64 host prints ...on LINUX/X64 with identical results
```

The binary embeds the Kotlin program, the full Kotlin/Native runtime with its
**default multi-threaded concurrent GC**, cosmopolitan libc, and a ~600-line shim layer
— for both architectures. Output is byte-identical to the ordinary glibc build of the
same program on every platform tested: **Linux (both architectures), macOS on Apple
Silicon (natively, no Rosetta), and Windows x86_64 — the latter two verified on real
hardware.** **We found no prior instance of Kotlin producing an APE binary** (July 2026
searches: web and GitHub, the cosmopolitan ecosystem's documented language ports and
discussions, JetBrains' YouTrack) — prior art exists for Rust/OCaml/Nim/CPython, none
that we could find for Kotlin. A negative search is not proof, so we claim exactly
that and no more.

**Verified execution matrix** (same `kotlin-poc.com` bytes everywhere):

| OS / arch | Result |
|---|---|
| Linux aarch64 (native) | ✅ golden output |
| Linux x86_64 (container + qemu-user) | ✅ golden output |
| **macOS arm64 (Apple Silicon, native — no Rosetta)** | ✅ **golden output, verified on real hardware** (after fixing wall #8, which only Linux masked) |
| **Windows x86_64** | ✅ **golden output, verified on real hardware** (note: exit codes surface in cosmo's Windows convention, status ≪ 8 — `exit42` reads as 10752 in `%ERRORLEVEL%`) |
| BSDs | engineered for, untested |
| macOS x86_64 (Intel) | engineered for, untested |

## How it works

Kotlin/Native compiles everything (program + runtime + stdlib) into **one LLVM module**.
Instead of fighting Kotlin's glibc-flavored *object code*, we intercept that module and
re-run codegen with cosmopolitan-compatible settings:

```
main.kt ──konanc -target linux_x64 / linux_arm64 (Kotlin 2.3.21, LLVM 19)──► out.bc  (whole-program LLVM module)
  out.bc ──Kotlin's own clang──► out.ll        (textual IR; K/N's bitcode is fork-specific)
  out.ll ──patches──► · ThreadRegistry recursive-mutex constant (wall #4)
                      · inject noredzone / +reserve-x18,+reserve-x28 into the IR's own
                        function attributes (wall #6 — they override codegen flags)
  out.ll ──clang 19 -femulated-tls -fno-pie (+arch flags)──► out_cosmo.o  (cosmo-safe codegen)
  out_cosmo.o ──objcopy --redefine-syms──► mmap→knshim_mmap etc., Kotlin object ONLY (wall #8)
  out_cosmo.o + shims + knshim_gnucxx ──<arch>-unknown-cosmo-c++──► per-arch APE
  x86_64 leg + aarch64 leg ──apelink──► kotlin-poc.com  (fat APE)
```

Kotlin 2.3.21 was chosen deliberately: its LLVM 19 matches cosmocc's bundled clang 19.

## The eight ABI walls (and their bridges)

| # | Wall | Symptom | Bridge |
|---|------|---------|--------|
| 1 | **TLS**: cosmo's thread-locals use `movq %gs:0x30` (patched GCC, Windows-TEB-style); stock LLVM emits `%fs:`-relative TLS, and cosmo never sets an fs base | SIGSEGV at first Kotlin TLS access (`fs_base=0`) | `-femulated-tls` at codegen + a 70-line `__emutls_get_address` over cosmo pthread keys (`shim/knshim_emutls.c`). Bonus: TLS becomes segment-register-free, i.e. portable to every OS by construction |
| 2 | **Weak gthread refs**: libstdc++'s "are threads active?" pattern references `pthread_*`/`sched_yield` as *weak* undefined; ld.bfd doesn't extract archive members for weak refs → they silently link as address 0 | `call 0x0` crashes in `initRuntime` and `condition_variable::wait` | Force extraction with `-Wl,-u,<sym>` for the full weak set, computed automatically from the inputs |
| 3 | **glibc-only symbols**: glibc 2.19 objects call `__fxstat`, function-form `isnan`, `dladdr`, `__pthread_key_create` — absent in cosmo | undefined references | 4 small functions in `shim/knshim_misc.c` (plus defensive companions `__xstat`/`__lxstat`/`__isnan`/`get_nprocs`), incl. cosmo→glibc `struct stat` layout translation |
| 4 | **Constant-ABI clash (the subtle one)**: glibc `PTHREAD_MUTEX_RECURSIVE=1`, but cosmo's `1` means NORMAL. Kotlin's `ThreadRegistry` uses `std::recursive_mutex`, whose GNU constructor stores glibc `__kind=1` at mutex offset 16; cosmo reads its type from a u64 at offset 8 | mutex silently non-recursive → deterministic self-deadlock in `initRuntime` (all GC modes) | Automated IR patch rewrites the 4-instruction constructor (`store i32 1 @+48` → `store i64 2 @+40`); plus `knshim_pthread_mutex*` translators (wired per wall #8) for any runtime `pthread_mutexattr_settype` path |
| 5 | **Runtime-value constants**: cosmo's `O_*`/`MAP_*`/`CLOCK_*` are runtime symbols carrying the *host OS's* values; glibc-compiled code passes hardcoded Linux values (works on Linux by coincidence, wrong elsewhere) | would misbehave on macOS/Windows only | `knshim_{mmap,open,clock_gettime}` translate Linux→cosmo constants (`shim/knshim_const.c`), wired into the Kotlin object per wall #8. Measured (M5): `mmap` and `open` are the only constant-taking libc imports the shipped Kotlin object makes — the `clock_gettime` redirect is defensive (chrono clocks go through `knshim_gnucxx`, which is compiled against cosmo headers and correct by construction) |
| 6 | **IR attributes override codegen flags**: Kotlin's IR functions carry baked `"target-features"` / attribute groups; command-line `-ffixed-x28`/`-mno-red-zone` do NOT apply to them during IR codegen | on aarch64 the object used **x28 — cosmo's TLS register** (320 uses, reproduced in M5-baseline) → cosmo's own TLS corrupted the instant Kotlin code ran (garbage tids, spurious ENOSYS, assert) | Inject `+reserve-x18,+reserve-x28` into every `target-features` string and `noredzone` into every attribute group, as an automated IR patch |
| 7 | **C++ runtime**: Kotlin's runtime references 22 GNU libstdc++ internals (std::thread/condition_variable/chrono/list/rbtree/exception_ptr); cosmo ships only LLVM libc++ — and the konan sysroot's prebuilt `libstdc++.a` is x18-unsafe on aarch64 | undefined references / register clobbering | `shim/knshim_gnucxx.cc`: a ~250-line GNU-ABI compat library — the 22 symbols re-implemented on cosmo primitives, declared in plain `namespace std` so mangling, Itanium argument passing, and `_State`'s vtable/typeinfo come out exactly right. Itanium-ABI symbols (`__cxa_*`, personality, operator new) come from cosmo's own C++ runtime, shared by both ABIs |
| 8 | **Interposition must be caller-scoped**: `-Wl,--wrap` on `mmap`/`clock_gettime`/`pthread_mutex_init` also intercepts *cosmopolitan's own internal calls*, whose arguments are cosmo-semantic (host-OS runtime values), not glibc | invisible on Linux (values coincide — the translation was the identity); on macOS it corrupted cosmo's early fd-table mmap (`__init_fds`/`_extend`, unchecked result) → SIGBUS before `main`, found via lldb on the ape-m1 loader | `objcopy --redefine-syms shim/redirect.map` renames the symbols inside the **Kotlin object only** (`mmap`→`knshim_mmap`, …); shims call the real cosmo functions; no `--wrap` anywhere |

Measured input surface (see `reports/`): the whole Kotlin program+runtime is **one object
file with only 99 undefined symbols** — 17 pthread (all satisfiable; no `pthread_attr_*`
at all), 34 libc (31 native, 3 shimmed), 46 C++ (24 native, 22 via the `knshim_gnucxx`
compat library), and 2 glibc-only (`__fxstat` translated, `__tls_get_addr` eliminated by
the codegen switch). Measured output (`reports/measurements.md` M5, both legs of the
shipped object): zero red-zone stores, zero `%fs`, zero x28 uses — versus 1,231 `%fs`
instructions / 320 x28 uses when the same IR is compiled without the fixes.

## Why recompiling the IR (Path B) rather than linking Kotlin's objects (Path A)?

We tried Path A as a control: konan's own codegen'd static library **links** fine with the
same shims, spawns threads, begins GC coordination — then hits wall #4 and deadlocks. The
recursive-mutex fix (and the TLS model switch) need IR access; prebuilt objects can't take
either. That is the load-bearing finding: **the LLVM module boundary — not the object/
archive boundary — is the right place to integrate Kotlin/Native with cosmopolitan.**

## Reproduce

Environment used: aarch64 Linux host (Apple-silicon sandbox), Docker, ~10 GB disk.
The Kotlin compiler runs x86_64-emulated (no linux-aarch64 K/N host exists — KT-36871);
cosmocc runs natively (its tools are fat APEs). On an x86_64 Linux host, skip the
binfmt/container parts and run konanc directly.

```sh
scripts/01-install-cosmocc.sh     # cosmocc 4.0.2 → /opt/cosmocc, native LLVM 19
scripts/02-binfmt-container.sh    # qemu binfmt (PF flags) + amd64 build container 'knc'
scripts/03-install-kotlin.sh      # kotlin-native 2.3.21 + pre-seeded ~/.konan deps
scripts/10-build-kotlin.sh        # main.kt → libpoc.a + out.bc for BOTH targets
                                  #   (linux_x64 → pathb/, linux_arm64 → arm64/), golden output
scripts/11-measure-symbols.sh     # the ABI-surface measurements → reports/
scripts/30-path-b-build.sh ~/kncosmo-build/pathb    # x86_64 out.bc → APE
scripts/31-fat-build.sh           # aarch64 leg + apelink → fat APE
scripts/40-verify.sh              # format + golden-output + exit-code checks (both arches)
scripts/41-measure-output.sh      # M5: scan the shipped objects → reports/ (--with-baseline
                                  #   also reproduces the pre-fix %fs / x28 numbers)
scripts/90-dist.sh                # package dist/ + SHA256SUMS over everything shipped
```

## Limitations and caveats

- **Verified on Linux (both architectures), macOS arm64, and Windows x86_64** — the
  latter two on real hardware (see matrix above). Still untested: the BSDs and Intel
  macOS (engineered for via the same runtime translations, but nobody has run them).
- The macOS/Windows verification is a smoke-level pass of the full PoC (threads,
  concurrent GC under ~200 MB churn, exceptions, exit codes) — not soak testing.
  On Windows, exit codes surface in cosmo's wait-status convention (`status << 8`),
  which native callers reading `%ERRORLEVEL%` must account for.
- `Platform.osFamily` reports `LINUX` everywhere (compile-time constant of the K/N
  target); `Platform.cpuArchitecture` is honest per fat-binary leg (X64/ARM64). A real
  "cosmo target" for Kotlin would want its own platform identity.
- Stack-trace symbolization is degraded (`dladdr` stubbed); traces show raw addresses.
- `exception_ptr`/`rethrow_exception` and `__throw_system_error` are fail-loud stubs in
  the GNU-ABI compat layer (the measured binary cannot create a live `exception_ptr`,
  and the throw helpers sit on effectively-fatal paths).
- Kotlin file I/O beyond stdout wasn't exercised (the PoC uses `println`/allocation/
  exceptions); `open`/`stat` translation exists but has little mileage.
- A from-source rebuild of the K/N runtime with cosmoc++ (our unneeded "Path C") remains
  the natural next hardening step — it would make OS constants correct by construction
  instead of by translation.

## Prior art

| Runtime | Approach | Cross-OS |
|---|---|---|
| Rust ([rust-ape-example](https://github.com/ahgamut/rust-ape-example)) | custom target, std rebuilt from source with cosmocc | limited (baked constants → effectively Linux-only) |
| OCaml (esperanto), Nim, CPython, PHP, Lua | runtime compiled from source with cosmocc | yes |
| Go | blocked (libc-free architecture) | — |
| GraalVM native-image | open feature request, no known success | — |
| **Kotlin/Native (this repo)** | **whole-program LLVM IR retargeted + runtime-ABI shims** | fat x86_64+aarch64; **verified on Linux, macOS (Apple Silicon, native) and Windows**; BSDs untested |

The IR-retarget approach is novel among these: no compiler patches, no runtime source
rebuild — the stock Kotlin compiler's output is transformed post-hoc.

## Repo map

`WRITEUP.md` the complete technical account · `src/kotlin/main.kt` PoC program ·
`shim/` the translation layer (`glibc_abi.h`, `knshim_{misc,emutls,wraps,const}.c`,
`knshim_gnucxx.cc`, `redirect.map`; `knshim_lockdiag.c` is the wall-4 diagnostic
logger, not linked into shipped binaries) · `scripts/` reproducible pipeline ·
`reports/` measured evidence (symbol inventories, toolchain ABI facts) ·
`notes/journal.md` gate-by-gate lab notebook · `launcher/` Path A control
experiment (kept as the artifact of a disproven path) · `dist/` the artifacts
(`kotlin-poc.com`/`.exe` + debug/bisection binaries + `RUN-ON-MACOS.md`, all
covered by `SHA256SUMS`) · `tests/expected-output.txt` golden output ·
`LICENSE` ISC.
