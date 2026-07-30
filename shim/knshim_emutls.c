/* Minimal __emutls_get_address for code compiled with -femulated-tls,
 * implemented over cosmopolitan's pthread keys. Matches compiler-rt/libgcc
 * emutls semantics: each thread_local variable has a control record; we
 * assign each a global 1-based index and give every thread a lazily grown
 * vector of per-thread object pointers, freed at thread exit.
 *
 * This is what makes Kotlin's thread-locals portable across every OS the
 * APE runs on: no %fs/%gs segment assumptions at all. */
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

typedef struct {
    uintptr_t size;
    uintptr_t align;
    union { uintptr_t index; void *ptr; } object;
    void *templ; /* initial image, or NULL for zero-init */
} emutls_control;

typedef struct {
    uintptr_t cap;
    uintptr_t dying; /* set when the first destructor round has seen this vec */
    void *slot[];
} emutls_vec;

static pthread_key_t g_key;
static pthread_once_t g_once = PTHREAD_ONCE_INIT;
static pthread_mutex_t g_mu = PTHREAD_MUTEX_INITIALIZER;
static uintptr_t g_nvars;

/* Teardown ordering: pthread key destructor order within a round is
 * unspecified, and instrumenting this path (an abort tripwire) showed that
 * Kotlin's runtime deinit DOES read a thread_local after this destructor on
 * every normal exit. Freeing on the first round would hand those late readers
 * a fresh zeroed object — silently wrong state. So the first round is a
 * GRACE round: keep the vector alive (re-register it) so same-round late
 * readers see their real values; the next destructor round reclaims it.
 * A reader arriving after the final free (would need 2+ extra rounds) gets
 * the fresh-zeroed fallback below, re-registered so it is freed in turn. */
static void emutls_thread_exit(void *p) {
    emutls_vec *v = p;
    if (!v) return;
    if (!v->dying) {
        v->dying = 1;
        pthread_setspecific(g_key, v);
        return;
    }
    for (uintptr_t i = 0; i < v->cap; i++) free(v->slot[i]);
    free(v);
}

static void emutls_init(void) {
    pthread_key_create(&g_key, emutls_thread_exit);
}

void *__emutls_get_address(emutls_control *c) {
    pthread_once(&g_once, emutls_init);

    uintptr_t idx = __atomic_load_n(&c->object.index, __ATOMIC_ACQUIRE);
    if (idx == 0) {
        pthread_mutex_lock(&g_mu);
        idx = c->object.index;
        if (idx == 0) {
            idx = ++g_nvars;
            __atomic_store_n(&c->object.index, idx, __ATOMIC_RELEASE);
        }
        pthread_mutex_unlock(&g_mu);
    }

    emutls_vec *v = pthread_getspecific(g_key);
    if (!v || v->cap < idx) {
        uintptr_t ncap = idx < 16 ? 16 : idx * 2;
        emutls_vec *nv = malloc(sizeof(emutls_vec) + ncap * sizeof(void *));
        if (!nv) abort();
        nv->cap = ncap;
        nv->dying = 0; /* (re)accessed → alive; destructor grace restarts */
        uintptr_t old = v ? v->cap : 0;
        if (old) memcpy(nv->slot, v->slot, old * sizeof(void *));
        memset(nv->slot + old, 0, (ncap - old) * sizeof(void *));
        free(v);
        v = nv;
        pthread_setspecific(g_key, v);
    }

    void *obj = v->slot[idx - 1];
    if (!obj) {
        uintptr_t align = c->align > sizeof(void *) ? c->align : sizeof(void *);
        if (posix_memalign(&obj, align, c->size)) abort();
        if (c->templ) memcpy(obj, c->templ, c->size);
        else memset(obj, 0, c->size);
        v->slot[idx - 1] = obj;
    }
    return obj;
}
