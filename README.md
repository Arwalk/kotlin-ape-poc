# Kotlin/Native → Cosmopolitan: Actually Portable Executables from Kotlin

## Verdict

**Yes — it works.** This repo contains a working pipeline that compiles a real Kotlin
program (garbage collection under load, exceptions, data classes, lambdas, strings,
exit codes) into a single **Actually Portable Executable** via [Cosmopolitan Libc](https://github.com/jart/cosmopolitan):

```
$ file dist/kotlin-poc.com     # MZqFpD polyglot: PE + ELF + Mach-O + shell script in one file
$ ./dist/kotlin-poc.com
CHECK: kotlin-native 2.3.21 on LINUX/X64
CHECK: features point=Point(x=3, y=4) doubled=2+4+6 lambda=42 s=NILTOK
CHECK: exceptions caught=boom finally=yes npe-caught deep=deep
CHECK: gc garbageChecksum=20004900 survivors=50 badSurvivors=0 chain=50
CHECK: done
```

The 803 KB binary embeds the Kotlin program, the full Kotlin/Native runtime with its
**default multi-threaded concurrent GC**, cosmopolitan libc, and a ~350-line shim layer.
Output is byte-identical to the ordinary glibc build of the same program, verified on
two Linux execution vectors. To the best of our knowledge (searched thoroughly in July
2026), **this is the first time Kotlin has produced an APE binary** — prior art exists
for Rust/OCaml/Nim/CPython, none for Kotlin.

**Honest status of the "runs everywhere" claim**: verified on Linux (x86_64 container +
qemu). macOS/Windows/BSD execution is *structurally addressed* (every identified
OS-dependent ABI assumption is translated at runtime, see below) but **not yet executed
on those systems** — this sandbox has no macOS/Windows hardware. `dist/RUN-ON-MACOS.md`
lets you run it on your Mac (Rosetta 2 — this build is x86_64-only).

## How it works

Kotlin/Native compiles everything (program + runtime + stdlib) into **one LLVM module**.
Instead of fighting Kotlin's glibc-flavored *object code*, we intercept that module and
re-run codegen with cosmopolitan-compatible settings:

```
main.kt ──konanc (Kotlin 2.3.21, LLVM 19)──► out.bc      (whole-program LLVM module)
  out.bc ──Kotlin's own clang──► out.ll                  (textual IR; K/N's bitcode is fork-specific)
  out.ll ──python patch──► fix ThreadRegistry recursive-mutex constant   (see wall #4)
  out.ll ──clang 19 -femulated-tls -mno-red-zone -fno-pie──► out_cosmo.o (cosmo-safe codegen)
  out_cosmo.o + shims + gcc-8.3 libstdc++.a ──x86_64-unknown-cosmo-cc──► kotlin-poc.com (APE)
```

Kotlin 2.3.21 was chosen deliberately: its LLVM 19 matches cosmocc's bundled clang 19.

## The five ABI walls (and their bridges)

| # | Wall | Symptom | Bridge |
|---|------|---------|--------|
| 1 | **TLS**: cosmo's thread-locals use `movq %gs:0x30` (patched GCC, Windows-TEB-style); stock LLVM emits `%fs:`-relative TLS, and cosmo never sets an fs base | SIGSEGV at first Kotlin TLS access (`fs_base=0`) | `-femulated-tls` at codegen + a 70-line `__emutls_get_address` over cosmo pthread keys (`shim/knshim_emutls.c`). Bonus: TLS becomes segment-register-free, i.e. portable to every OS by construction |
| 2 | **Weak gthread refs**: libstdc++'s "are threads active?" pattern references `pthread_*`/`sched_yield` as *weak* undefined; ld.bfd doesn't extract archive members for weak refs → they silently link as address 0 | `call 0x0` crashes in `initRuntime` and `condition_variable::wait` | Force extraction with `-Wl,-u,<sym>` for the full weak set, computed automatically from the inputs |
| 3 | **glibc-only symbols**: glibc 2.19 objects call `__fxstat`, function-form `isnan`, `dladdr`, `__pthread_key_create`, `get_nprocs` — absent in cosmo | undefined references | 5 small functions in `shim/knshim_misc.c`, incl. cosmo→glibc `struct stat` layout translation |
| 4 | **Constant-ABI clash (the subtle one)**: glibc `PTHREAD_MUTEX_RECURSIVE=1`, but cosmo's `1` means NORMAL. Kotlin's `ThreadRegistry` uses `std::recursive_mutex`, whose GNU constructor stores glibc `__kind=1` at mutex offset 16; cosmo reads its type from a u64 at offset 8 | mutex silently non-recursive → deterministic self-deadlock in `initRuntime` (all GC modes) | Automated IR patch rewrites the 4-instruction constructor (`store i32 1 @+48` → `store i64 2 @+40`); plus `--wrap` translators for any runtime `pthread_mutexattr_settype` path |
| 5 | **Runtime-value constants**: cosmo's `O_*`/`MAP_*`/`CLOCK_*` are runtime symbols carrying the *host OS's* values; glibc-compiled code passes hardcoded Linux values (works on Linux by coincidence, wrong elsewhere) | would misbehave on macOS/Windows only | `--wrap=mmap/open/clock_gettime` translate Linux→cosmo constants (`shim/knshim_const.c`). These three are the *only* constant-taking libc imports the binary makes |
| — | **C++ runtime**: Kotlin's runtime references 22 GNU libstdc++ internals (std::thread/condition_variable/chrono/list/rbtree); cosmo ships only LLVM libc++ | undefined references | Link the konan sysroot's gcc-8.3 `libstdc++.a` — only the thread/chrono/containers members get extracted; their pthread/clock calls land in cosmo (+ wraps). Itanium-ABI symbols (`__cxa_*`, personality, operator new) come from cosmo's libc++abi and are shared by both ABIs |

Measured input surface (see `reports/`): the whole Kotlin program+runtime is **one object
file with only 101 undefined symbols** — 17 pthread (all satisfiable; no `pthread_attr_*`
at all), 36 libc (31 native, 5 shimmed), 46 C++ (24 native, 22 via libstdc++.a), zero
red-zone stores in the recompiled code, zero `%fs` after emulated TLS.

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
scripts/10-build-kotlin.sh        # main.kt → libpoc.a, out.bc, golden output
scripts/11-measure-symbols.sh     # the ABI-surface measurements → reports/
scripts/30-path-b-build.sh ~/kncosmo-build/pathb    # out.bc → kotlin-poc APE
scripts/40-verify.sh              # format + golden-output + exit-code checks
scripts/90-dist.sh                # package dist/
```

## Limitations and caveats

- **Only Linux execution is verified.** The cross-OS story is engineered (walls #1/#4/#5
  translated at runtime) but untested on macOS/Windows/BSD. Windows additionally relies
  on `-mno-red-zone` (applied) and cosmo's WIN32 layer for threads/GC timing — genuinely
  unknown territory until executed.
- **x86_64 only.** A fat binary needs an aarch64 half. The classic blocker (cosmo reserves
  x28 as its aarch64 TLS register) is actually dissolved by this pipeline (`-ffixed-x28`
  is a stock clang flag, and emulated TLS avoids TPIDR/x28 conventions entirely), so
  Kotlin's `linux_arm64` target + `aarch64-unknown-cosmo-cc` + `apelink` is credible
  future work — just not done here.
- `Platform.osFamily` reports `LINUX` everywhere (compile-time constant of the K/N target).
  A real "cosmo target" for Kotlin would want its own platform identity.
- Stack-trace symbolization is degraded (`dladdr` stubbed); traces show raw addresses.
- The gcc-8.3 libstdc++ members carry residual glibc-era assumptions we translate at the
  libc boundary; a from-source rebuild of the K/N runtime against cosmo headers (our
  unneeded "Path C") would eliminate that class entirely and is the natural hardening step.
- Kotlin file I/O beyond stdout wasn't exercised (the PoC uses `println`/allocation/
  exceptions); `open`/`stat` translation exists but has little mileage.

## Prior art

| Runtime | Approach | Cross-OS |
|---|---|---|
| Rust ([rust-ape-example](https://github.com/ahgamut/rust-ape-example)) | custom target, std rebuilt from source with cosmocc | limited (baked constants → effectively Linux-only) |
| OCaml (esperanto), Nim, CPython, PHP, Lua | runtime compiled from source with cosmocc | yes |
| Go | blocked (libc-free architecture) | — |
| GraalVM native-image | open feature request, no known success | — |
| **Kotlin/Native (this repo)** | **whole-program LLVM IR retargeted + runtime-ABI shims** | Linux-verified; others engineered, untested |

The IR-retarget approach is novel among these: no compiler patches, no runtime source
rebuild — the stock Kotlin compiler's output is transformed post-hoc.

## Repo map

`src/kotlin/main.kt` PoC program · `shim/` the 5-file translation layer ·
`scripts/` reproducible pipeline · `reports/` measured evidence (symbol inventories,
toolchain ABI facts) · `notes/journal.md` gate-by-gate lab notebook ·
`dist/` the artifacts + `RUN-ON-MACOS.md` · `tests/expected-output.txt` golden output.
