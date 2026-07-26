/* Linux-constant → cosmopolitan-constant translation for the three
 * constant-taking libc calls the Kotlin/Native output actually makes:
 *   mmap (MAP_* baked by the K/N allocator code),
 *   open (O_* baked),
 *   clock_gettime (CLOCK_* baked by libstdc++ chrono).
 * cosmo's constants are runtime symbols carrying the HOST OS's values, so on
 * Linux this translation is the identity; on macOS/Windows/BSD it is what
 * makes the glibc-compiled callers correct. Linked with -Wl,--wrap=mmap etc.
 */
#include <sys/mman.h>
#include <fcntl.h>
#include <time.h>
#include <errno.h>
#include <stdarg.h>
#include <stdint.h>
#include "glibc_abi.h"

void *__real_mmap(void *addr, size_t len, int prot, int flags, int fd, int64_t off);
int __real_open(const char *path, int flags, ...);
int __real_clock_gettime(int clock, struct timespec *ts);

void *__wrap_mmap(void *addr, size_t len, int prot, int gflags, int fd, int64_t off) {
    int cflags = 0;
    if (gflags & GLIBC_MAP_SHARED) cflags |= MAP_SHARED;
    if (gflags & GLIBC_MAP_PRIVATE) cflags |= MAP_PRIVATE;
    if (gflags & GLIBC_MAP_FIXED) cflags |= MAP_FIXED;
    if (gflags & GLIBC_MAP_ANONYMOUS) cflags |= MAP_ANONYMOUS;
    if (gflags & GLIBC_MAP_NORESERVE) cflags |= MAP_NORESERVE;
    /* GLIBC_MAP_STACK and other hints have no portable cosmo equivalent; drop. */
    return __real_mmap(addr, len, prot, cflags, fd, off); /* PROT_* values are universal */
}

int __wrap_open(const char *path, int gflags, ...) {
    int cflags;
    switch (gflags & GLIBC_O_ACCMODE) {
        case GLIBC_O_WRONLY: cflags = O_WRONLY; break;
        case GLIBC_O_RDWR:   cflags = O_RDWR;   break;
        default:             cflags = O_RDONLY; break;
    }
    if (gflags & GLIBC_O_CREAT) cflags |= O_CREAT;
    if (gflags & GLIBC_O_EXCL) cflags |= O_EXCL;
    if (gflags & GLIBC_O_TRUNC) cflags |= O_TRUNC;
    if (gflags & GLIBC_O_APPEND) cflags |= O_APPEND;
    if (gflags & GLIBC_O_NONBLOCK) cflags |= O_NONBLOCK;
    if (gflags & GLIBC_O_DIRECTORY) cflags |= O_DIRECTORY;
    if (gflags & GLIBC_O_NOFOLLOW) cflags |= O_NOFOLLOW;
    if (gflags & GLIBC_O_CLOEXEC) cflags |= O_CLOEXEC;
    if (gflags & GLIBC_O_CREAT) {
        va_list ap;
        va_start(ap, gflags);
        int mode = va_arg(ap, int);
        va_end(ap);
        return __real_open(path, cflags, mode);
    }
    return __real_open(path, cflags);
}

int __wrap_clock_gettime(int gclock, struct timespec *ts) {
    int c;
    switch (gclock) {
        case GLIBC_CLOCK_REALTIME:           c = CLOCK_REALTIME; break;
        case GLIBC_CLOCK_MONOTONIC:          c = CLOCK_MONOTONIC; break;
        case GLIBC_CLOCK_PROCESS_CPUTIME_ID: c = CLOCK_PROCESS_CPUTIME_ID; break;
        case GLIBC_CLOCK_THREAD_CPUTIME_ID:  c = CLOCK_THREAD_CPUTIME_ID; break;
        case GLIBC_CLOCK_MONOTONIC_RAW:      c = CLOCK_MONOTONIC; break;
        default: errno = EINVAL; return -1;
    }
    return __real_clock_gettime(c, ts);
}
