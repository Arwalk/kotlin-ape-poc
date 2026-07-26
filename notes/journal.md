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
