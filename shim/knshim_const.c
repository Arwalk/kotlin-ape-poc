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

/* PROT_* is the one constant family passed through untranslated. That is
 * measured, not assumed: cosmo's PROT_* are compile-time literals equal to
 * glibc's values — unlike its O_, MAP_ and CLOCK_ families, which are
 * runtime symbols carrying host-OS values. */
_Static_assert(PROT_NONE == GLIBC_PROT_NONE && PROT_READ == GLIBC_PROT_READ &&
               PROT_WRITE == GLIBC_PROT_WRITE && PROT_EXEC == GLIBC_PROT_EXEC,
               "PROT_* must be identical in cosmo and glibc for pass-through");

void *knshim_mmap(void *addr, size_t len, int prot, int gflags, int fd, int64_t off) {
    int cflags = 0;
    if (gflags & GLIBC_MAP_SHARED) cflags |= MAP_SHARED;
    if (gflags & GLIBC_MAP_PRIVATE) cflags |= MAP_PRIVATE;
    if (gflags & GLIBC_MAP_FIXED) cflags |= MAP_FIXED;
    if (gflags & GLIBC_MAP_ANONYMOUS) cflags |= MAP_ANONYMOUS;
    if (gflags & GLIBC_MAP_NORESERVE) cflags |= MAP_NORESERVE;
    /* Anything else is DELIBERATELY dropped, not forwarded: unmapped glibc
     * bits (GLIBC_MAP_STACK 0x20000, MAP_POPULATE, ...) are advisory hints on
     * Linux with no portable cosmo equivalent, and forwarding a glibc bit
     * pattern into cosmo's runtime-valued flag space is exactly the wall-#5
     * bug class. Dropping a hint degrades performance at worst; the mapping
     * semantics (shared/private/fixed/anon/noreserve) are all translated. */
    return mmap(addr, len, prot, cflags, fd, off);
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
    if (gflags & GLIBC_O_NOCTTY) cflags |= O_NOCTTY;
    if (gflags & GLIBC_O_DIRECTORY) cflags |= O_DIRECTORY;
    if (gflags & GLIBC_O_NOFOLLOW) cflags |= O_NOFOLLOW;
    if (gflags & GLIBC_O_CLOEXEC) cflags |= O_CLOEXEC;
    /* Remaining glibc bits (O_ASYNC, O_DIRECT, O_NOATIME, O_PATH, O_TMPFILE,
     * O_SYNC/O_DSYNC, O_LARGEFILE) are DELIBERATELY dropped: unreferenced by
     * the measured binary, several have no portable cosmo equivalent, and
     * forwarding untranslated bits is the wall-#5 bug class. Extend the
     * translation table above if a future caller needs one of them. */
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
