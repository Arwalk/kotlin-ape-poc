# M-series measurements (2026-07-30)

## M1 — libpoc.a member census
```
libpoc.a.o
... total members: 1
```

## M2 — undefined-symbol inventory (libpoc.a)
- total undefined: 99
- of which weak (the wall-#2 gthread references): 7
- by bucket / satisfiability:
```
libc               34 total,   31 satisfied by cosmo libs,    3 unresolved
glibc-only          2 total,    0 satisfied by cosmo libs,    2 unresolved
c++                46 total,   24 satisfied by cosmo libs,   22 unresolved
pthread            17 total,   17 satisfied by cosmo libs,    0 unresolved
```
- unresolved list (needs shim/stub):
```
c++  _ZNKSt8__detail20_Prime_rehash_policy14_M_need_rehashEmmm
c++  _ZNSt15__exception_ptr13exception_ptrC1ERKS0_
c++  _ZNSt15__exception_ptr13exception_ptrD1Ev
c++  _ZNSt18condition_variable10notify_allEv
c++  _ZNSt18condition_variable10notify_oneEv
c++  _ZNSt18condition_variable4waitERSt11unique_lockISt5mutexE
c++  _ZNSt18condition_variableC1Ev
c++  _ZNSt18condition_variableD1Ev
c++  _ZNSt6chrono3_V212steady_clock3nowEv
c++  _ZNSt6chrono3_V212system_clock3nowEv
c++  _ZNSt6thread15_M_start_threadESt10unique_ptrINS_6_StateESt14default_deleteIS1_EEPFvvE
c++  _ZNSt6thread20hardware_concurrencyEv
c++  _ZNSt6thread4joinEv
c++  _ZNSt6thread6_StateD2Ev
c++  _ZNSt8__detail15_List_node_base11_M_transferEPS0_S1_
c++  _ZNSt8__detail15_List_node_base7_M_hookEPS0_
c++  _ZNSt8__detail15_List_node_base9_M_unhookEv
c++  _ZSt17rethrow_exceptionNSt15__exception_ptr13exception_ptrE
c++  _ZSt18_Rb_tree_incrementPKSt18_Rb_tree_node_base
c++  _ZSt20__throw_system_errori
c++  _ZSt25__throw_bad_function_callv
c++  _ZTINSt6thread6_StateE
glibc-only  __fxstat
glibc-only  __tls_get_addr
libc  __pthread_key_create
libc  dladdr
libc  isnan
```

## M3 — machine-code scan (libpoc.a, x86_64)
- `%fs:` segment-prefixed instructions: 0
- calls to __tls_get_addr in code: 0
- stores below %rsp (red-zone heuristic): 0

## M4 — out.bc (whole-program LLVM module)
- size: 977160 bytes
- target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"
- target triple = "x86_64-unknown-linux-gnu"
- thread_local variables by model:
```
     19 thread_local
```
- personality functions:
```
    782 personality ptr @__gxx_personality_v0
```
- module-level undefined (declare-only) count:
  113
- out.ll lines: 82018

## M5 — shipped-object scan: out_cosmo.o (2026-07-30)

### x86_64 leg (/home/agent/kncosmo-build/pathb/out_cosmo.o)
- `%fs:` segment-prefixed instructions: 0
- calls to __tls_get_addr: 0
- stores below %rsp (red-zone heuristic): 0
- undefined symbols: 86
- libc-translation surface (post-objcopy knshim_* redirects visible):
```
knshim_mmap
knshim_open
knshim_pthread_mutex_init
munmap
sleep
write
```

### aarch64 leg (/home/agent/kncosmo-build/arm64/out_cosmo.o)
- uses of x28 (cosmo's reserved TLS register): 0
- uses of x18 (cosmo's reserved platform register): 0
- undefined symbols: 86
- import-surface diff vs the x86_64 leg:
```
< __cpu_model
> __aarch64_cas4_acq_rel
> __aarch64_ldadd4_acq_rel
< isnan
```

### M5-baseline — the BEFORE numbers, reproduced from unpatched IR
- x86_64, same flags as 30-path-b-build.sh but WITHOUT -femulated-tls:
  - `%fs:` instructions: 1231  (wall #1's crash source; 0 in the shipped object)
- aarch64, 31-fat-build.sh's flags (incl. -ffixed-x28) but WITHOUT the
  +reserve-x18,+reserve-x28 target-features patch:
  - uses of x28 DESPITE -ffixed-x28: 320  (wall #6: IR attributes override the flag; 0 in the shipped object)
