/* Glue for glibc-2.19-isms referenced by Kotlin/Native objects but absent
 * from cosmopolitan. Compiled with COSMO headers (x86_64-unknown-cosmo-cc). */
#include <sys/stat.h>
#include <string.h>
#include <pthread.h>
#include <unistd.h>
#include "glibc_abi.h"

/* glibc 2.19 inlines stat()/fstat() into versioned __xstat wrappers.
 * Translate cosmo's struct stat into the glibc x86_64 layout. */
static void stat_cosmo_to_glibc(const struct stat *cs, struct glibc_stat *gs) {
    memset(gs, 0, sizeof *gs);
    gs->st_dev = cs->st_dev;
    gs->st_ino = cs->st_ino;
    gs->st_nlink = cs->st_nlink;
    gs->st_mode = cs->st_mode;
    gs->st_uid = cs->st_uid;
    gs->st_gid = cs->st_gid;
    gs->st_rdev = cs->st_rdev;
    gs->st_size = cs->st_size;
    gs->st_blksize = cs->st_blksize;
    gs->st_blocks = cs->st_blocks;
    gs->st_atim.tv_sec = cs->st_atim.tv_sec;
    gs->st_atim.tv_nsec = cs->st_atim.tv_nsec;
    gs->st_mtim.tv_sec = cs->st_mtim.tv_sec;
    gs->st_mtim.tv_nsec = cs->st_mtim.tv_nsec;
    gs->st_ctim.tv_sec = cs->st_ctim.tv_sec;
    gs->st_ctim.tv_nsec = cs->st_ctim.tv_nsec;
}

int __fxstat(int ver, int fd, struct glibc_stat *gbuf) {
    (void)ver;
    struct stat cs;
    int rc = fstat(fd, &cs);
    if (rc == 0) stat_cosmo_to_glibc(&cs, gbuf);
    return rc;
}

int __xstat(int ver, const char *path, struct glibc_stat *gbuf) {
    (void)ver;
    struct stat cs;
    int rc = stat(path, &cs);
    if (rc == 0) stat_cosmo_to_glibc(&cs, gbuf);
    return rc;
}

int __lxstat(int ver, const char *path, struct glibc_stat *gbuf) {
    (void)ver;
    struct stat cs;
    int rc = lstat(path, &cs);
    if (rc == 0) stat_cosmo_to_glibc(&cs, gbuf);
    return rc;
}

/* glibc-internal alias used by libstdc++'s gthread layer. */
int __pthread_key_create(pthread_key_t *key, void (*destructor)(void *)) {
    return pthread_key_create(key, destructor);
}

/* glibc exports isnan() as a real function; cosmo only has the macro. */
int isnan(double x) { return __builtin_isnan(x); }
int __isnan(double x) { return __builtin_isnan(x); }

/* glibc-ism historically used by libstdc++'s std::thread::hardware_concurrency.
 * Unreferenced by the measured binary (knshim_gnucxx.cc implements
 * hardware_concurrency directly on sysconf); kept as a defensive companion. */
int get_nprocs(void) {
    long n = sysconf(_SC_NPROCESSORS_ONLN);
    return n > 0 ? (int)n : 1;
}

/* Kotlin/Native uses dladdr for stack-trace symbolization; cosmo has no
 * dynamic linker. Failing gracefully degrades traces to raw addresses. */
struct knshim_dl_info {
    const char *dli_fname;
    void *dli_fbase;
    const char *dli_sname;
    void *dli_saddr;
};
int dladdr(const void *addr, struct knshim_dl_info *info) {
    (void)addr;
    if (info) memset(info, 0, sizeof *info);
    return 0; /* lookup failed */
}
