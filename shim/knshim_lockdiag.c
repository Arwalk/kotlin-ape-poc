/* Diagnostic-only: linked with -Wl,--wrap=... to trace locking with raw
 * addresses. Not part of the final PoC binary. */
#include <pthread.h>
#include <stdio.h>
#include <stdint.h>

int __real_pthread_mutex_lock(pthread_mutex_t *m);
int __real_pthread_mutex_unlock(pthread_mutex_t *m);
int __real_pthread_cond_wait(pthread_cond_t *c, pthread_mutex_t *m);
int __real_pthread_cond_timedwait(pthread_cond_t *c, pthread_mutex_t *m, const struct timespec *ts);
int __real_pthread_cond_broadcast(pthread_cond_t *c);
int __real_pthread_cond_signal(pthread_cond_t *c);
int __real_pthread_create(pthread_t *t, const pthread_attr_t *a, void *(*f)(void *), void *arg);

#define T ((unsigned long)(uintptr_t)pthread_self())
#define RA __builtin_return_address(0)

int __wrap_pthread_mutex_lock(pthread_mutex_t *m) {
    fprintf(stderr, "[%lx] lock   %p from %p\n", T, (void *)m, RA);
    int rc = __real_pthread_mutex_lock(m);
    fprintf(stderr, "[%lx] locked %p rc=%d\n", T, (void *)m, rc);
    return rc;
}
int __wrap_pthread_mutex_unlock(pthread_mutex_t *m) {
    fprintf(stderr, "[%lx] unlock %p from %p\n", T, (void *)m, RA);
    return __real_pthread_mutex_unlock(m);
}
int __wrap_pthread_cond_wait(pthread_cond_t *c, pthread_mutex_t *m) {
    fprintf(stderr, "[%lx] cwait  c=%p m=%p from %p\n", T, (void *)c, (void *)m, RA);
    int rc = __real_pthread_cond_wait(c, m);
    fprintf(stderr, "[%lx] cwoke  c=%p rc=%d\n", T, (void *)c, rc);
    return rc;
}
int __wrap_pthread_cond_timedwait(pthread_cond_t *c, pthread_mutex_t *m, const struct timespec *ts) {
    fprintf(stderr, "[%lx] ctwait c=%p m=%p from %p\n", T, (void *)c, (void *)m, RA);
    int rc = __real_pthread_cond_timedwait(c, m, ts);
    fprintf(stderr, "[%lx] ctwoke c=%p rc=%d\n", T, (void *)c, rc);
    return rc;
}
int __wrap_pthread_cond_broadcast(pthread_cond_t *c) {
    fprintf(stderr, "[%lx] bcast  c=%p from %p\n", T, (void *)c, RA);
    return __real_pthread_cond_broadcast(c);
}
int __wrap_pthread_cond_signal(pthread_cond_t *c) {
    fprintf(stderr, "[%lx] signal c=%p from %p\n", T, (void *)c, RA);
    return __real_pthread_cond_signal(c);
}
int __wrap_pthread_create(pthread_t *t, const pthread_attr_t *a, void *(*f)(void *), void *arg) {
    fprintf(stderr, "[%lx] create fn=%p from %p\n", T, (void *)f, RA);
    int rc = __real_pthread_create(t, a, f, arg);
    fprintf(stderr, "[%lx] created tid=%lx rc=%d\n", T, t ? (unsigned long)(uintptr_t)*t : 0, rc);
    return rc;
}
