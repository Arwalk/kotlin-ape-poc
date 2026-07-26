/* Linux-constant → cosmopolitan-constant translation for the constant-taking
 * libc calls the Kotlin/Native objects make: mmap (MAP_*), open (O_*),
 * clock_gettime (CLOCK_*).
 *
 * These are wired up by renaming the symbols INSIDE the Kotlin object with
 * `objcopy --redefine-syms shim/redirect.map` (mmap -> knshim_mmap, ...).
 * Do NOT use -Wl,--wrap for this: --wrap is link-global and also intercepts
 * cosmopolitan's OWN internal calls, which pass cosmo's runtime (host-OS)
 * constants — on Linux the values coincide so it appears to work, on macOS
 * it corrupts cosmo's early fd-table mmap and crashes before main.
 *
 * cosmo's constants are runtime symbols carrying the HOST OS's values, so on
 * Linux this translation is the identity; on macOS/Windows/BSD it is what
 * makes the glibc-compiled callers correct.
 */
#include <sys/mman.h>
#include <fcntl.h>
#include <time.h>
#include <errno.h>
#include <stdarg.h>
#include <stdint.h>
#include "glibc_abi.h"

void *knshim_mmap(void *addr, size_t len, int prot, int gflags, int fd, int64_t off) {
    int cflags = 0;
    if (gflags & GLIBC_MAP_SHARED) cflags |= MAP_SHARED;
    if (gflags & GLIBC_MAP_PRIVATE) cflags |= MAP_PRIVATE;
    if (gflags & GLIBC_MAP_FIXED) cflags |= MAP_FIXED;
    if (gflags & GLIBC_MAP_ANONYMOUS) cflags |= MAP_ANONYMOUS;
    if (gflags & GLIBC_MAP_NORESERVE) cflags |= MAP_NORESERVE;
    /* GLIBC_MAP_STACK and other hints have no portable cosmo equivalent; drop. */
    return mmap(addr, len, prot, cflags, fd, off); /* PROT_* values are universal */
}

int knshim_open(const char *path, int gflags, ...) {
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
        return open(path, cflags, mode);
    }
    return open(path, cflags);
}

int knshim_clock_gettime(int gclock, struct timespec *ts) {
    int c;
    switch (gclock) {
        case GLIBC_CLOCK_REALTIME:           c = CLOCK_REALTIME; break;
        case GLIBC_CLOCK_MONOTONIC:          c = CLOCK_MONOTONIC; break;
        case GLIBC_CLOCK_PROCESS_CPUTIME_ID: c = CLOCK_PROCESS_CPUTIME_ID; break;
        case GLIBC_CLOCK_THREAD_CPUTIME_ID:  c = CLOCK_THREAD_CPUTIME_ID; break;
        case GLIBC_CLOCK_MONOTONIC_RAW:      c = CLOCK_MONOTONIC; break;
        default: errno = EINVAL; return -1;
    }
    return clock_gettime(c, ts);
}
