/* Mutex-kind protocol translation for glibc-compiled Kotlin/libstdc++ code.
 *
 *   glibc: NORMAL/DEFAULT=0  RECURSIVE=1  ERRORCHECK=2  ADAPTIVE=3
 *   cosmo: DEFAULT=0  NORMAL=1  RECURSIVE=2  ERRORCHECK=3
 *
 * Wired up via `objcopy --redefine-syms shim/redirect.map` applied to the
 * Kotlin object ONLY (pthread_mutexattr_* -> knshim_*, pthread_mutex_init ->
 * knshim_pthread_mutex_init). Never use -Wl,--wrap here: it would also
 * intercept cosmopolitan-internal callers whose attr values are already
 * cosmo-semantic, silently mistranslating them (e.g. cosmo NORMAL=1 read as
 * glibc RECURSIVE).
 *
 * The caller's glibc pthread_mutexattr_t (4 bytes) is treated as an opaque
 * type slot so cosmo's own attr layout/size never touches caller memory.
 */
#include <pthread.h>
#include <errno.h>
#include <stdint.h>

#define GLIBC_MUTEX_NORMAL     0
#define GLIBC_MUTEX_RECURSIVE  1
#define GLIBC_MUTEX_ERRORCHECK 2
#define GLIBC_MUTEX_ADAPTIVE   3

int knshim_pthread_mutexattr_init(void *attr) {
    *(int32_t *)attr = GLIBC_MUTEX_NORMAL;
    return 0;
}

int knshim_pthread_mutexattr_settype(void *attr, int glibc_type) {
    if (glibc_type < 0 || glibc_type > 3) return EINVAL;
    *(int32_t *)attr = glibc_type;
    return 0;
}

int knshim_pthread_mutexattr_destroy(void *attr) {
    (void)attr;
    return 0;
}

int knshim_pthread_mutex_init(pthread_mutex_t *m, const void *attr) {
    if (!attr) return pthread_mutex_init(m, 0);
    int cosmo_type;
    switch (*(const int32_t *)attr) {
        case GLIBC_MUTEX_RECURSIVE:  cosmo_type = PTHREAD_MUTEX_RECURSIVE;  break;
        case GLIBC_MUTEX_ERRORCHECK: cosmo_type = PTHREAD_MUTEX_ERRORCHECK; break;
        default:                     cosmo_type = PTHREAD_MUTEX_NORMAL;     break;
    }
    pthread_mutexattr_t ca;
    pthread_mutexattr_init(&ca);
    pthread_mutexattr_settype(&ca, cosmo_type);
    int rc = pthread_mutex_init(m, &ca);
    pthread_mutexattr_destroy(&ca);
    return rc;
}
