// Minimal GNU-libstdc++-ABI compatibility library, implemented on cosmopolitan.
//
// The Kotlin/Native runtime bitcode was compiled against GNU libstdc++ headers,
// so it references 22 out-of-line libstdc++ symbols (measured in
// reports/symbols.csv): std::thread, std::condition_variable, std::chrono
// clocks, list/rbtree/hashtable internals, exception_ptr, two throw helpers.
// Linking the konan sysroot's prebuilt libstdc++.a works on x86_64 but is
// UNSAFE on aarch64 (gcc-8.3 glibc code clobbers x18, cosmo's reserved
// register). This file re-implements that exact surface with cosmo's own
// compiler, making both architectures self-contained and x18-clean.
//
// Declarations deliberately mirror GNU's (plain `namespace std`, no inline
// version namespace), so the mangled names — and the Itanium ABI for passing
// unique_ptr, returning pair, emitting _State's vtable/typeinfo — come out
// exactly as the Kotlin objects expect. Do NOT include any C++ standard
// headers here; only C headers are safe in this TU.

#include <pthread.h>
#include <time.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <errno.h>

namespace std {

// ---- minimal layout-compatible stand-ins used in mangled signatures ----
class mutex {
public:
    char _b[40]; // glibc pthread_mutex_t buffer; cosmo's is also 40 bytes
};
template <class M> class unique_lock {
public:
    M *_m;
    bool _owns;
};
template <class T1, class T2> struct pair {
    T1 first;
    T2 second;
};
template <class T> struct default_delete {};
template <class T, class D = default_delete<T>> class unique_ptr {
public:
    T *_ptr;
    // Non-trivial dtor keeps the Itanium indirect-argument convention that the
    // GNU-compiled caller uses (a trivial class would be passed in a register).
    ~unique_ptr() {}
    T *release() noexcept { T *p = _ptr; _ptr = nullptr; return p; }
};

// ---- std::condition_variable (GNU layout: a pthread_cond_t buffer, 48B) ----
//
// Clock semantics (verified against the Kotlin IR, not assumed): the zeroed
// buffer is cosmo's default cond, whose timed wait measures CLOCK_REALTIME.
// wait_for/wait_until are NOT among the 22 out-of-line symbols — they are
// gcc-8.3 libstdc++ code inlined into the Kotlin bitcode, and that era's
// condition_variable converts EVERY timed wait to a __clock_t = system_clock
// (i.e. REALTIME) absolute deadline before calling pthread_cond_timedwait.
// Evidence: the module's single pthread_cond_timedwait call site
// (RepeatedTimer<steady_clock>::Run, the GC scheduler's periodic loop) calls
// _V2::system_clock::now() alongside _V2::steady_clock::now() — the classic
//   wait_until(lock, system_clock::now() + (deadline - steady_clock::now()))
// conversion. So a REALTIME-waiting cond is the semantically correct match on
// every OS, including Windows; --strace showed the expected clean 10-second
// timedwait loop. Residual wart (inherited from gcc<10 on glibc too, not
// introduced here): a wall-clock jump stretches or shortens in-flight waits.
class condition_variable {
public:
    char _buf[48]; // cosmo pthread_cond_t is 32 bytes — fits
    condition_variable();
    ~condition_variable();
    void wait(unique_lock<mutex> &lock);
    void notify_one() noexcept;
    void notify_all() noexcept;
};

condition_variable::condition_variable() { memset(_buf, 0, sizeof _buf); }
condition_variable::~condition_variable() { pthread_cond_destroy((pthread_cond_t *)_buf); }
void condition_variable::wait(unique_lock<mutex> &lock) {
    pthread_cond_wait((pthread_cond_t *)_buf, (pthread_mutex_t *)lock._m);
}
void condition_variable::notify_one() noexcept { pthread_cond_signal((pthread_cond_t *)_buf); }
void condition_variable::notify_all() noexcept { pthread_cond_broadcast((pthread_cond_t *)_buf); }

// ---- std::thread (GNU ABI: _M_id is a pthread_t; _State is polymorphic) ----
class thread {
public:
    struct _State {
        virtual ~_State();          // emits D0/D1/D2 + vtable + typeinfo
        virtual void _M_run() = 0;  // Kotlin's _State_impl overrides this
    };
    struct id {
        unsigned long _M_thread;
    };
    id _M_id;

    void _M_start_thread(unique_ptr<_State, default_delete<_State>> state, void (*)());
    void join();
    static unsigned int hardware_concurrency() noexcept;
};

thread::_State::~_State() {}

extern "C" void *knshim_thread_trampoline(void *arg) {
    thread::_State *st = (thread::_State *)arg;
    st->_M_run();
    delete st;
    return nullptr;
}

void thread::_M_start_thread(unique_ptr<_State, default_delete<_State>> state, void (*)()) {
    _State *st = state.release();
    pthread_t tid;
    int rc = pthread_create(&tid, nullptr, knshim_thread_trampoline, st);
    if (rc != 0) {
        fprintf(stderr, "knshim: pthread_create failed (%d)\n", rc);
        abort();
    }
    _M_id._M_thread = (unsigned long)(uintptr_t)tid;
}

void __throw_system_error(int err); // defined below; fail-loud

void thread::join() {
    // GNU join() throws system_error(EINVAL) on a joinless (id==0) thread;
    // pthread_join(0, ...) would be UB. Route through the fail-loud stub.
    if (_M_id._M_thread == 0) __throw_system_error(EINVAL);
    pthread_join((pthread_t)(uintptr_t)_M_id._M_thread, nullptr);
    _M_id._M_thread = 0;
}

unsigned int thread::hardware_concurrency() noexcept {
    long n = sysconf(_SC_NPROCESSORS_ONLN);
    return n > 0 ? (unsigned int)n : 0;
}

// ---- std::chrono _V2 clocks (nanoseconds since epoch, returned as i64) ----
namespace chrono {
namespace _V2 {
struct steady_clock {
    struct time_point { long long __d; };
    static time_point now() noexcept;
};
struct system_clock {
    struct time_point { long long __d; };
    static time_point now() noexcept;
};
steady_clock::time_point steady_clock::now() noexcept {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return { (long long)ts.tv_sec * 1000000000LL + ts.tv_nsec };
}
system_clock::time_point system_clock::now() noexcept {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    return { (long long)ts.tv_sec * 1000000000LL + ts.tv_nsec };
}
} // namespace _V2
} // namespace chrono

// ---- std::__detail::_List_node_base (libstdc++ list internals) ----
namespace __detail {
struct _List_node_base {
    _List_node_base *_M_next;
    _List_node_base *_M_prev;
    void _M_hook(_List_node_base *position) noexcept;
    void _M_unhook() noexcept;
    void _M_transfer(_List_node_base *first, _List_node_base *last) noexcept;
};

void _List_node_base::_M_hook(_List_node_base *position) noexcept {
    _M_next = position;
    _M_prev = position->_M_prev;
    position->_M_prev->_M_next = this;
    position->_M_prev = this;
}

void _List_node_base::_M_unhook() noexcept {
    _M_prev->_M_next = _M_next;
    _M_next->_M_prev = _M_prev;
}

void _List_node_base::_M_transfer(_List_node_base *first, _List_node_base *last) noexcept {
    if (this != last) {
        last->_M_prev->_M_next = this;
        first->_M_prev->_M_next = last;
        this->_M_prev->_M_next = first;
        _List_node_base *tmp = _M_prev;
        _M_prev = last->_M_prev;
        last->_M_prev = first->_M_prev;
        first->_M_prev = tmp;
    }
}

// ---- std::__detail::_Prime_rehash_policy ----
class _Prime_rehash_policy {
public:
    float _M_max_load_factor;         // offset 0
    mutable unsigned long _M_next_resize; // offset 8
    pair<bool, unsigned long> _M_need_rehash(unsigned long nbkt, unsigned long nelt,
                                             unsigned long nins) const;
};

static const unsigned long knshim_primes[] = {
    13, 29, 59, 127, 257, 541, 1109, 2357, 5087, 10273, 20753, 42043,
    85229, 172933, 351061, 712697, 1447153, 2938679, 5967347, 12117689,
    24607243, 49969847, 101473717, 206062531, 418451333, 849823397,
};

static unsigned long knshim_next_prime(unsigned long n) {
    for (unsigned long p : knshim_primes)
        if (p >= n) return p;
    return n | 1;
}

pair<bool, unsigned long> _Prime_rehash_policy::_M_need_rehash(
        unsigned long nbkt, unsigned long nelt, unsigned long nins) const {
    if (nelt + nins > _M_next_resize) {
        double min_bkts = (double)(nelt + nins) / (double)_M_max_load_factor + 1.0;
        unsigned long growth = nbkt * 2;
        unsigned long want = min_bkts > (double)growth ? (unsigned long)min_bkts : growth;
        unsigned long newbkt = knshim_next_prime(want);
        _M_next_resize = (unsigned long)((double)newbkt * (double)_M_max_load_factor);
        return { true, newbkt };
    }
    return { false, 0 };
}
} // namespace __detail

// ---- std::__exception_ptr::exception_ptr ----
// The Kotlin binary never references std::current_exception (measured), so a
// live non-null exception_ptr cannot exist; copies/destroys of the null one
// are trivial and anything else is a loud failure rather than corruption.
namespace __exception_ptr {
class exception_ptr {
public:
    void *_M_exception_object;
    exception_ptr(const exception_ptr &other) noexcept;
    ~exception_ptr() noexcept;
};
exception_ptr::exception_ptr(const exception_ptr &other) noexcept
    : _M_exception_object(other._M_exception_object) {
    if (_M_exception_object) {
        fprintf(stderr, "knshim: non-null exception_ptr copied (unsupported)\n");
        abort();
    }
}
exception_ptr::~exception_ptr() noexcept {
    if (_M_exception_object) abort();
}
} // namespace __exception_ptr

void rethrow_exception(__exception_ptr::exception_ptr p) {
    (void)p;
    fprintf(stderr, "knshim: std::rethrow_exception is unsupported in this build\n");
    abort();
}

// ---- throw helpers ----
// GNU code calls these on std::thread/std::function failure paths. A real
// implementation would throw std::system_error / std::bad_function_call;
// mixing those across the two C++ runtimes is possible (the exception base
// classes are unversioned) but overkill for paths that are fatal here anyway.
void __throw_system_error(int err) {
    fprintf(stderr, "knshim: __throw_system_error(%d)\n", err);
    abort();
}
void __throw_bad_function_call() {
    fprintf(stderr, "knshim: __throw_bad_function_call\n");
    abort();
}

// ---- std::_Rb_tree_increment (map/set iterator successor) ----
struct _Rb_tree_node_base {
    int _M_color; // enum, 4 bytes + 4 padding
    _Rb_tree_node_base *_M_parent;
    _Rb_tree_node_base *_M_left;
    _Rb_tree_node_base *_M_right;
};

static _Rb_tree_node_base *knshim_rb_increment(_Rb_tree_node_base *x) {
    if (x->_M_right) {
        x = x->_M_right;
        while (x->_M_left) x = x->_M_left;
    } else {
        _Rb_tree_node_base *y = x->_M_parent;
        while (x == y->_M_right) {
            x = y;
            y = y->_M_parent;
        }
        if (x->_M_right != y) x = y; // header special case
    }
    return x;
}

const _Rb_tree_node_base *_Rb_tree_increment(const _Rb_tree_node_base *x) noexcept {
    return knshim_rb_increment(const_cast<_Rb_tree_node_base *>(x));
}

} // namespace std
