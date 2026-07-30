#ifndef KNSHIM_GLIBC_ABI_H
#define KNSHIM_GLIBC_ABI_H
/*
 * Hand-declared glibc ABI: the layouts and constant values that Kotlin/
 * Native's objects were compiled against — glibc 2.19 for the x86_64 leg,
 * glibc 2.25 (generic layout) for the aarch64 leg; each arch branch below is
 * cross-checked against its konan sysroot headers
 * (x86_64-unknown-linux-gnu-gcc-8.3.0-glibc-2.19 /
 *  aarch64-unknown-linux-gnu-gcc-8.3.0-glibc-2.25). This file is compiled
 * with COSMO headers only — nothing here may include glibc headers.
 * Everything referenced by the shims is above the "reserved" marker further
 * down; declarations below it are unused ABI research kept for future
 * translation work.
 */

#include <stdint.h>

/* ---- struct stat (glibc; arch-specific layout) ---- */
struct glibc_timespec { int64_t tv_sec; int64_t tv_nsec; };

#if defined(__x86_64__)
struct glibc_stat {                  /* x86_64: 144 bytes */
    uint64_t st_dev;                 /*   0 */
    uint64_t st_ino;                 /*   8 */
    uint64_t st_nlink;               /*  16 */
    uint32_t st_mode;                /*  24 */
    uint32_t st_uid;                 /*  28 */
    uint32_t st_gid;                 /*  32 */
    uint32_t __pad0;                 /*  36 */
    uint64_t st_rdev;                /*  40 */
    int64_t  st_size;                /*  48 */
    int64_t  st_blksize;             /*  56 */
    int64_t  st_blocks;              /*  64 */
    struct glibc_timespec st_atim;   /*  72 */
    struct glibc_timespec st_mtim;   /*  88 */
    struct glibc_timespec st_ctim;   /* 104 */
    int64_t  __glibc_reserved[3];    /* 120..144 */
};
_Static_assert(sizeof(struct glibc_stat) == 144, "glibc stat layout");
#elif defined(__aarch64__)
struct glibc_stat {                  /* aarch64 (glibc generic): 128 bytes */
    uint64_t st_dev;                 /*   0 */
    uint64_t st_ino;                 /*   8 */
    uint32_t st_mode;                /*  16 */
    uint32_t st_nlink;               /*  20 */
    uint32_t st_uid;                 /*  24 */
    uint32_t st_gid;                 /*  28 */
    uint64_t st_rdev;                /*  32 */
    uint64_t __pad1;                 /*  40 */
    int64_t  st_size;                /*  48 */
    int32_t  st_blksize;             /*  56 */
    int32_t  __pad2;                 /*  60 */
    int64_t  st_blocks;              /*  64 */
    struct glibc_timespec st_atim;   /*  72 */
    struct glibc_timespec st_mtim;   /*  88 */
    struct glibc_timespec st_ctim;   /* 104 */
    int32_t  __glibc_reserved[2];    /* 120..128 */
};
_Static_assert(sizeof(struct glibc_stat) == 128, "glibc stat layout");
#else
#error "unsupported architecture"
#endif

/* ---- pthread type sizes (glibc 2.19 x86_64) ----
 * cosmo sizes measured on this toolchain: mutex 40 (==glibc), cond 32 (<48),
 * rwlock 16 (<56), once 4 (==), key 4 (==), pthread_t 8 (==), attr 64 (>56!).
 * Only the attr family would need indirection — and M2 measured that the
 * Kotlin output references no pthread_attr_* symbol at all. */

/* ---- open(2) flags (Linux x86_64 / glibc) ---- */
#define GLIBC_O_RDONLY    0x0000
#define GLIBC_O_WRONLY    0x0001
#define GLIBC_O_RDWR      0x0002
#define GLIBC_O_ACCMODE   0x0003
#define GLIBC_O_CREAT     0x0040
#define GLIBC_O_EXCL      0x0080
#define GLIBC_O_NOCTTY    0x0100
#define GLIBC_O_TRUNC     0x0200
#define GLIBC_O_APPEND    0x0400
#define GLIBC_O_NONBLOCK  0x0800
#define GLIBC_O_DIRECTORY 0x10000
#define GLIBC_O_NOFOLLOW  0x20000
#define GLIBC_O_CLOEXEC   0x80000

/* ---- mmap(2) flags (Linux x86_64) ---- */
#define GLIBC_PROT_NONE   0x0
#define GLIBC_PROT_READ   0x1
#define GLIBC_PROT_WRITE  0x2
#define GLIBC_PROT_EXEC   0x4
#define GLIBC_MAP_SHARED    0x01
#define GLIBC_MAP_PRIVATE   0x02
#define GLIBC_MAP_FIXED     0x10
#define GLIBC_MAP_ANONYMOUS 0x20
#define GLIBC_MAP_NORESERVE 0x4000
#define GLIBC_MAP_STACK     0x20000

/* ---- clockids (Linux) ---- */
#define GLIBC_CLOCK_REALTIME           0
#define GLIBC_CLOCK_MONOTONIC          1
#define GLIBC_CLOCK_PROCESS_CPUTIME_ID 2
#define GLIBC_CLOCK_THREAD_CPUTIME_ID  3
#define GLIBC_CLOCK_MONOTONIC_RAW      4

/* ======================================================================
 * RESERVED — nothing below this marker is referenced by any shim. These are
 * verified ABI facts kept for future translation work (signal delivery,
 * pthread_attr_* indirection) that the measured binary turned out not to
 * need. Delete freely if that work never happens.
 * ====================================================================== */

/* glibc pthread_attr_t is 56 bytes; cosmo's is 64 — the one caller-buffer
 * overflow hazard in the pthread family (moot per M2, see above). */
#define GLIBC_SIZEOF_PTHREAD_ATTR_T 56

/* ---- signal numbers (Linux x86_64) ---- */
#define GLIBC_SIGHUP    1
#define GLIBC_SIGINT    2
#define GLIBC_SIGQUIT   3
#define GLIBC_SIGILL    4
#define GLIBC_SIGTRAP   5
#define GLIBC_SIGABRT   6
#define GLIBC_SIGBUS    7
#define GLIBC_SIGFPE    8
#define GLIBC_SIGKILL   9
#define GLIBC_SIGUSR1  10
#define GLIBC_SIGSEGV  11
#define GLIBC_SIGUSR2  12
#define GLIBC_SIGPIPE  13
#define GLIBC_SIGALRM  14
#define GLIBC_SIGTERM  15
#define GLIBC_SIGCHLD  17
#define GLIBC_SIGCONT  18
#define GLIBC_SIGSTOP  19
#define GLIBC_SIGTSTP  20
#define GLIBC_SIGXCPU  24
#define GLIBC_SIGXFSZ  25

/* ---- glibc sigset_t is 128 bytes; struct sigaction (x86_64):
 *   0: handler/sigaction fn ptr
 *   8: sa_mask (128 bytes)
 * 136: sa_flags (int)
 * 144: sa_restorer (fn ptr)   -- total 152 bytes ---- */
struct glibc_sigaction {
    void    *handler;        /* sa_handler or sa_sigaction */
    uint8_t  sa_mask[128];
    int32_t  sa_flags;
    uint32_t __pad;
    void    *sa_restorer;
};
_Static_assert(sizeof(struct glibc_sigaction) == 152, "glibc sigaction layout");

#define GLIBC_SA_NOCLDSTOP 0x00000001
#define GLIBC_SA_SIGINFO   0x00000004
#define GLIBC_SA_ONSTACK   0x08000000
#define GLIBC_SA_RESTART   0x10000000
#define GLIBC_SA_NODEFER   0x40000000
#define GLIBC_SA_RESETHAND 0x80000000

#endif /* KNSHIM_GLIBC_ABI_H */
