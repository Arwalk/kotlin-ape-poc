# cosmocc 4.0.2 inventory (verified on this machine, 2026-07-26)

## Toolchain layout
- `cosmocc` / `cosmoc++`: GCC 14.1.0 drivers building BOTH x86_64 and aarch64 and apelinking a fat APE.
  `-mclang` switches the underlying compiler to the bundled **clang 19.1.0-rc3** (`libexec/clang`,
  built via ahgamut/superconfigure; default triple x86_64-unknown-linux-gnu).
- Per-arch tools in `bin/`: `x86_64-linux-cosmo-{gcc,g++,ld,ld.bfd,nm,objcopy,objdump,ar,...}` and aarch64 equivalents.
- APE machinery: `apelink`, `assimilate`, `fixupobj`, loaders `ape-x86_64.elf`, `ape-aarch64.elf`, `ape-x86_64.macho`.
- Per-arch lib dir `x86_64-linux-cosmo/lib/`: `ape.lds`, `crt.o`, `ape.o`, `ape-no-modify-self.o`,
  **`libcosmo.a` (61MB — the real libc)**, `libcxx.a` (19MB, LLVM libc++), plus **8-byte stub archives**:
  `libc.a`, `libstdc++.a`, `libgcc_s.a`, `libunwind.a`, `libdl.a`, `libm.a`, `libpthread.a`, `librt.a`
  (so glibc-style `-lstdc++ -ldl -lm -lpthread` link lines succeed as no-ops).
  Mode variants: `dbg/`, `tiny/`, `optlinux/`.
- Smoke test: C and C++ (exceptions) hello both compile and run **natively on this aarch64 host** (fat APE).
  `file` reports the APE as "DOS/MBR boot sector" (expected polyglot header).
- apt llvm-19 (19.1.7, native aarch64) installed for bitcode surgery: llvm-dis/opt/llc.

## C++ runtime
- The ONLY real C++ runtime shipped is **LLVM libc++** (`libcxx.a`); `libstdc++.a` is an empty stub.
- Implication for Kotlin/Native: GNU-libstdc++-mangled refs (`_ZNSt7__cxx11...`) will NOT resolve;
  Itanium-common symbols (`_Znwm`, `_ZdlPv`, `__cxa_*`, `__gxx_personality_v0`, `_ZSt9terminatev`)
  should resolve via libcxx.a / builtin runtime. Actual referenced surface to be measured (M2).

## Canonical clang invocation (captured via `cosmocc -mclang -v`, x86_64 leg)
```
libexec/clang --target=x86_64 -D__COSMOPOLITAN__ -D__COSMOCC__ -D__FATCOSMOCC__ \
  -include libc/integral/normalize.inc -fno-semantic-interposition -fno-optimize-sibling-calls \
  -mno-omit-leaf-frame-pointer -mno-tls-direct-seg-refs -fpatchable-function-entry=18,16 \
  -DFTRACE -DSYSDEBUG -fno-pie -nostdinc -isystem $COSMO/include -fno-omit-frame-pointer
```
aarch64 leg adds `-ffixed-x18 -ffixed-x28 -fsigned-char -fpatchable-function-entry=7,6`
(x28 = cosmo's TLS register → any aarch64 code NOT built with -ffixed-x28 is unsafe).
cosmocc hard-rejects: `-S -r -pie -shared -nostdlib -mred-zone -fsanitize=thread`; ignores `-fPIC`; `-mno-red-zone` accepted (default).

## Symbol presence in libcosmo.a (x86_64) — measured with x86_64-linux-cosmo-nm
DEFINED: full pthread API (`pthread_mutex_init/lock`, `pthread_create`, `pthread_key_create`, ...),
`__errno_location`, `mmap`, `clock_gettime`, `nanosleep`, `sigaction`, `stat/fstat/lstat`, `opendir/readdir`,
`malloc/calloc/posix_memalign`, **`__cxa_thread_atexit` AND `__cxa_thread_atexit_impl`** (present in 4.0.2,
contrary to older reports).
ABSENT: `__xstat`/`__fxstat`/`__lxstat` (old-glibc stat wrappers), `__tls_get_addr` (no dynamic TLS),
`__memcpy_chk`/`__printf_chk` (fortify), `__libc_start_main`.

## pthread type sizes: cosmo (measured via sizeof program) vs glibc 2.19 x86_64 (sysroot headers)
| type | cosmo | glibc 2.19 | verdict for glibc-compiled callers |
|---|---|---|---|
| pthread_mutex_t | 40 | 40 | ✅ identical — pass through |
| pthread_cond_t | 32 | 48 | ✅ cosmo smaller — fits caller buffer |
| pthread_rwlock_t | 16 | 56 | ✅ fits |
| pthread_attr_t | **64** | **56** | ❌ cosmo LARGER — shim required (attr family only) |
| pthread_once_t | 4 | 4 | ✅ |
| pthread_key_t | 4 | 4 | ✅ |
| pthread_t | 8 | 8 | ✅ |

→ The pthread ABI problem reduces to translating the `pthread_attr_*` family (+ attr arg of `pthread_create`).
  **Superseded by M2** (`measurements.md`): the Kotlin/Native output references *no* `pthread_attr_*`
  symbol at all (threads are created with NULL attrs), so even that translation turned out unnecessary.

## Kotlin/Native 2.3.21 side facts
- Dist at /opt/kotlin-native; deps pre-fetched into ~/.konan/{cache,dependencies}:
  glibc-2.19/gcc-8.3.0 sysroot, **llvm-19-x86_64-linux-essentials-109** (LLVM 19 — matches cosmo clang 19),
  libffi, lldb. (LLVM archive lives under `resources/llvm/19-x86_64-linux/` on the CDN.)
- glibc 2.19 sysroot pthread sizes confirmed from `bits/pthreadtypes.h` (see table).
- Standard link recipe (konan.properties): `ld.lld ... -Bstatic -lstdc++ -Bdynamic -ldl -lm -lpthread
  --defsym __cxa_demangle=Konan_cxa_demangle --gc-sections`; staticLibraryRelocationMode=pic.
