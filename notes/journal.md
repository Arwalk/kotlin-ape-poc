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
