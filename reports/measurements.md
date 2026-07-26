# M-series measurements (2026-07-26)

## M1 — libpoc.a member census
```
libpoc.a.o
... total members: 1
```

## M2 — undefined-symbol inventory (libpoc.a)
- total undefined: 101
- by bucket / satisfiability:
```
libc               36 total,   31 satisfied by cosmo libs,    5 unresolved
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
libc  
libc  __pthread_key_create
libc  dladdr
libc  isnan
libc  libpoc.a.o:
```

## M3 — machine-code scan (libpoc.a, x86_64)
- `%fs:` segment-prefixed instructions: 0
- calls to __tls_get_addr in code: 0
- stores below %rsp (red-zone heuristic): 0

## M4 — out.bc (whole-program LLVM module)
- size: 977160 bytes
