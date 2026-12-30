#define _POSIX_C_SOURCE 200809L
/* hapl_runtime.c — see hapl_runtime.h for the contract.
 *
 * ISO C17. Hosted builds (default) use malloc/free + libc string/memory.
 * HAPL_FREESTANDING builds use a static bump arena and self-supplied
 * memcpy/memset/memmove/strlen (compilers may still emit calls to them).
 */
#include "hapl_runtime.h"

#ifndef HAPL_FREESTANDING
#ifdef _WIN32
#include <io.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifndef _WIN32
#include <pthread.h>
#include <sched.h>
#include <unistd.h>
#else
#include <winsock2.h>
#include <windows.h>
#include <direct.h>
#endif
#endif

void (*hapl_write_hook)(const char *data, size_t len) = NULL;
int hapl_argc = 0;
char **hapl_argv = NULL;

#ifdef HAPL_FREESTANDING
/* Self-supplied memory functions (avoid libc dependency). */
void *memcpy(void *dst, const void *src, size_t n) {
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    size_t i;
    for (i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}
void *memset(void *dst, int c, size_t n) {
    unsigned char *d = (unsigned char *)dst;
    size_t i;
    for (i = 0; i < n; i++) {
        d[i] = (unsigned char)c;
    }
    return dst;
}
void *memmove(void *dst, const void *src, size_t n) {
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    size_t i;
    if (d < s) {
        for (i = 0; i < n; i++) {
            d[i] = s[i];
        }
    } else {
        for (i = n; i > 0; i--) {
            d[i - 1] = s[i - 1];
        }
    }
    return dst;
}
int memcmp(const void *a, const void *b, size_t n) {
    const unsigned char *x = (const unsigned char *)a;
    const unsigned char *y = (const unsigned char *)b;
    size_t i;
    for (i = 0; i < n; i++) {
        if (x[i] != y[i]) {
            return (int)x[i] - (int)y[i];
        }
    }
    return 0;
}
static size_t hapl_strlen(const char *s) {
    size_t n = 0;
    while (s[n] != '\0') {
        n++;
    }
    return n;
}
#endif

/* ---------- allocator interface + trap handler ---------- */

static hapl_alloc_fn hapl_custom_alloc = NULL;
static hapl_free_fn hapl_custom_free = NULL;
static void *hapl_custom_ctx = NULL;
static hapl_trap_fn hapl_trap_handler = NULL;
static void *hapl_trap_ctx = NULL;

void hapl_set_allocator(hapl_alloc_fn alloc_fn, hapl_free_fn free_fn, void *ctx) {
    hapl_custom_alloc = alloc_fn;
    hapl_custom_free = free_fn;
    hapl_custom_ctx = ctx;
}

void hapl_reset_allocator(void) {
    hapl_custom_alloc = NULL;
    hapl_custom_free = NULL;
    hapl_custom_ctx = NULL;
}

void hapl_set_trap_handler(hapl_trap_fn fn, void *ctx) {
    hapl_trap_handler = fn;
    hapl_trap_ctx = ctx;
}

/* Hosted-only routing helpers: freestanding builds route through
 * hapl_alloc's custom-allocator check directly and never call these. */
#ifndef HAPL_FREESTANDING
static void *hapl_mem_alloc(size_t size, size_t align) {
    if (hapl_custom_alloc != NULL) {
        void *ptr = hapl_custom_alloc(hapl_custom_ctx, size, align == 0 ? 1u : align);
        if (ptr == NULL) {
            hapl_fail("out of memory (custom allocator)");
        }
        return ptr;
    }
    (void)align;
    return malloc(size == 0 ? 1u : size);
}

static void hapl_mem_free(void *ptr) {
    if (ptr == NULL) {
        return;
    }
    if (hapl_custom_free != NULL) {
        hapl_custom_free(hapl_custom_ctx, ptr);
        return;
    }
    free(ptr);
}
#endif

_Noreturn void hapl_fail(const char *message) {
    if (hapl_trap_handler != NULL) {
        /* Borrowed view of the trap message (no allocation in the trap
         * path); handlers must not retain or free it. */
        hapl_String msg;
        const char *text = message != NULL ? message : "(null)";
#ifndef HAPL_FREESTANDING
        msg.len = strlen(text);
#else
        msg.len = hapl_strlen(text);
#endif
        msg.ptr = (char *)text;
        msg.cap = 0;
        hapl_trap_handler(hapl_trap_ctx, msg);
    }
#ifndef HAPL_FREESTANDING
    fprintf(stderr, "hapl: runtime failure: %s\n", message != NULL ? message : "(null)");
    fflush(stderr);
    abort();
#else
    (void)message;
    for (;;) {
    }
#endif
}

/* ---------- allocation ---------- */

#ifndef HAPL_FREESTANDING
typedef struct hapl_Slab {
    struct hapl_Slab *next;
    size_t cap;
    size_t used;
    unsigned char *buf;
} hapl_Slab;

static hapl_Slab *hapl_slab_head = NULL;

static void *hapl_alloc_slow(size_t size, size_t align) {
    size_t cap = size < 65536u ? 65536u : size;
    hapl_Slab *slab = (hapl_Slab *)malloc(sizeof(hapl_Slab));
    if (slab == NULL) {
        hapl_fail("out of memory (arena slab)");
    }
    slab->buf = (unsigned char *)malloc(cap);
    if (slab->buf == NULL) {
        hapl_fail("out of memory (arena buffer)");
    }
    slab->cap = cap;
    slab->used = 0;
    slab->next = hapl_slab_head;
    hapl_slab_head = slab;
    return hapl_alloc(size, align);
}
#else
#ifndef HAPL_ARENA_SIZE
#define HAPL_ARENA_SIZE 262144u
#endif
static unsigned char hapl_arena[HAPL_ARENA_SIZE];
static size_t hapl_arena_used = 0;
#endif

static uint64_t hapl_alloc_total = 0;

void *hapl_alloc(size_t size, size_t align) {
    uintptr_t cur;
    hapl_alloc_total += (uint64_t)size;
    if (hapl_custom_alloc != NULL) {
        void *ptr = hapl_custom_alloc(hapl_custom_ctx, size, align == 0 ? 1u : align);
        if (ptr == NULL) {
            hapl_fail("out of memory (custom allocator)");
        }
        return ptr;
    }
    uintptr_t aligned;
    if (align == 0) {
        align = 1;
    }
#ifndef HAPL_FREESTANDING
    if (hapl_slab_head == NULL) {
        return hapl_alloc_slow(size, align);
    }
    cur = (uintptr_t)(hapl_slab_head->buf + hapl_slab_head->used);
    aligned = (cur + (uintptr_t)(align - 1)) & ~(uintptr_t)(align - 1);
    if ((size_t)(aligned - (uintptr_t)hapl_slab_head->buf) + size > hapl_slab_head->cap) {
        return hapl_alloc_slow(size, align);
    }
    hapl_slab_head->used = (size_t)(aligned - (uintptr_t)hapl_slab_head->buf) + size;
    memset((void *)aligned, 0, size);
    return (void *)aligned;
#else
    cur = (uintptr_t)(hapl_arena + hapl_arena_used);
    aligned = (cur + (uintptr_t)(align - 1)) & ~(uintptr_t)(align - 1);
    if ((size_t)(aligned - (uintptr_t)hapl_arena) + size > sizeof(hapl_arena)) {
        hapl_fail("out of memory (freestanding arena exhausted)");
    }
    hapl_arena_used = (size_t)(aligned - (uintptr_t)hapl_arena) + size;
    memset((void *)aligned, 0, size);
    return (void *)aligned;
#endif
}

uint64_t hapl_alloc_total_bytes(void) { return hapl_alloc_total; }
void hapl_arena_reset(void) {
#ifndef HAPL_FREESTANDING
    hapl_Slab *s = hapl_slab_head;
    while (s != NULL) {
        hapl_Slab *next = s->next;
        free(s->buf);
        free(s);
        s = next;
    }
    hapl_slab_head = NULL;
#else
    hapl_arena_used = 0;
#endif
    hapl_alloc_total = 0;
}

void *hapl_alloc_copy(const void *src, size_t size) {
    void *dst = hapl_alloc(size, 8u);
    if (size > 0) {
        memcpy(dst, src, size);
    }
    return dst;
}

size_t hapl_check_index(size_t length, uint64_t index) {
    if (index >= (uint64_t)length) {
        hapl_fail("index out of bounds");
    }
    return (size_t)index;
}

/* ---------- checked arithmetic: 64-bit core ---------- */

int64_t hapl_add_i64(int64_t a, int64_t b) {
    if ((b > 0 && a > INT64_MAX - b) || (b < 0 && a < INT64_MIN - b)) {
        hapl_fail("integer overflow (add)");
    }
    return a + b;
}
int64_t hapl_sub_i64(int64_t a, int64_t b) {
    if ((b < 0 && a > INT64_MAX + b) || (b > 0 && a < INT64_MIN + b)) {
        hapl_fail("integer overflow (sub)");
    }
    return a - b;
}
int64_t hapl_mul_i64(int64_t a, int64_t b) {
    uint64_t ua = a < 0 ? ~(uint64_t)a + 1u : (uint64_t)a;
    uint64_t ub = b < 0 ? ~(uint64_t)b + 1u : (uint64_t)b;
    uint64_t prod;
    bool neg = (a < 0) != (b < 0);
    uint64_t limit = neg ? (uint64_t)INT64_MAX + 1u : (uint64_t)INT64_MAX;
    if (ua != 0 && ub > UINT64_MAX / ua) {
        hapl_fail("integer overflow (mul)");
    }
    prod = ua * ub;
    if (prod > limit) {
        hapl_fail("integer overflow (mul)");
    }
    if (!neg) {
        return (int64_t)prod;
    }
    if (prod == (uint64_t)INT64_MAX + 1u) {
        return INT64_MIN;
    }
    return -(int64_t)prod;
}
int64_t hapl_div_i64(int64_t a, int64_t b) {
    if (b == 0) {
        hapl_fail("division by zero");
    }
    if (a == INT64_MIN && b == -1) {
        hapl_fail("integer overflow (div INT_MIN/-1)");
    }
    return a / b;
}
int64_t hapl_mod_i64(int64_t a, int64_t b) {
    if (b == 0) {
        hapl_fail("division by zero (mod)");
    }
    if (a == INT64_MIN && b == -1) {
        hapl_fail("integer overflow (mod INT_MIN/-1)");
    }
    return a % b;
}
uint64_t hapl_add_u64(uint64_t a, uint64_t b) {
    if (a > UINT64_MAX - b) {
        hapl_fail("integer overflow (add unsigned)");
    }
    return a + b;
}
uint64_t hapl_sub_u64(uint64_t a, uint64_t b) {
    if (a < b) {
        hapl_fail("integer overflow (sub unsigned)");
    }
    return a - b;
}
uint64_t hapl_mul_u64(uint64_t a, uint64_t b) {
    if (a != 0 && b > UINT64_MAX / a) {
        hapl_fail("integer overflow (mul unsigned)");
    }
    return a * b;
}
uint64_t hapl_div_u64(uint64_t a, uint64_t b) {
    if (b == 0) {
        hapl_fail("division by zero");
    }
    return a / b;
}
uint64_t hapl_mod_u64(uint64_t a, uint64_t b) {
    if (b == 0) {
        hapl_fail("division by zero (mod)");
    }
    return a % b;
}

/* ---------- checked arithmetic: narrower widths via 64-bit ---------- */

#define HAPL_NARROW_SIGNED(NAME, TYPE, MINV, MAXV)                                     \
    static TYPE hapl_check_range_##NAME(int64_t v) {                                   \
        if (v < (int64_t)(MINV) || v > (int64_t)(MAXV)) {                              \
            hapl_fail("integer overflow (narrowing)");                                 \
        }                                                                              \
        return (TYPE)v;                                                                \
    }
HAPL_NARROW_SIGNED(i32, int32_t, INT32_MIN, INT32_MAX)
HAPL_NARROW_SIGNED(i16, int16_t, INT16_MIN, INT16_MAX)
HAPL_NARROW_SIGNED(i8, int8_t, INT8_MIN, INT8_MAX)

#define HAPL_NARROW_UNSIGNED(NAME, TYPE, MAXV)                                         \
    static TYPE hapl_check_range_##NAME(uint64_t v) {                                  \
        if (v > (uint64_t)(MAXV)) {                                                    \
            hapl_fail("integer overflow (narrowing unsigned)");                        \
        }                                                                              \
        return (TYPE)v;                                                                \
    }
HAPL_NARROW_UNSIGNED(u32, uint32_t, UINT32_MAX)
HAPL_NARROW_UNSIGNED(u16, uint16_t, UINT16_MAX)
HAPL_NARROW_UNSIGNED(u8, uint8_t, UINT8_MAX)

int64_t hapl_neg_i64(int64_t a) { return hapl_sub_i64(0, a); }
int32_t hapl_neg_i32(int32_t a) { return hapl_check_range_i32(hapl_sub_i64(0, (int64_t)a)); }
int16_t hapl_neg_i16(int16_t a) { return hapl_check_range_i16(hapl_sub_i64(0, (int64_t)a)); }
int8_t hapl_neg_i8(int8_t a) { return hapl_check_range_i8(hapl_sub_i64(0, (int64_t)a)); }

int32_t hapl_add_i32(int32_t a, int32_t b) { return hapl_check_range_i32(hapl_add_i64((int64_t)a, (int64_t)b)); }
int32_t hapl_sub_i32(int32_t a, int32_t b) { return hapl_check_range_i32(hapl_sub_i64((int64_t)a, (int64_t)b)); }
int32_t hapl_mul_i32(int32_t a, int32_t b) { return hapl_check_range_i32(hapl_mul_i64((int64_t)a, (int64_t)b)); }
int32_t hapl_div_i32(int32_t a, int32_t b) { return hapl_check_range_i32(hapl_div_i64((int64_t)a, (int64_t)b)); }
int32_t hapl_mod_i32(int32_t a, int32_t b) { return hapl_check_range_i32(hapl_mod_i64((int64_t)a, (int64_t)b)); }
uint32_t hapl_add_u32(uint32_t a, uint32_t b) { return hapl_check_range_u32(hapl_add_u64((uint64_t)a, (uint64_t)b)); }
uint32_t hapl_sub_u32(uint32_t a, uint32_t b) { return hapl_check_range_u32(hapl_sub_u64((uint64_t)a, (uint64_t)b)); }
uint32_t hapl_mul_u32(uint32_t a, uint32_t b) { return hapl_check_range_u32(hapl_mul_u64((uint64_t)a, (uint64_t)b)); }
uint32_t hapl_div_u32(uint32_t a, uint32_t b) { return hapl_check_range_u32(hapl_div_u64((uint64_t)a, (uint64_t)b)); }
uint32_t hapl_mod_u32(uint32_t a, uint32_t b) { return hapl_check_range_u32(hapl_mod_u64((uint64_t)a, (uint64_t)b)); }
int16_t hapl_add_i16(int16_t a, int16_t b) { return hapl_check_range_i16(hapl_add_i64((int64_t)a, (int64_t)b)); }
int16_t hapl_sub_i16(int16_t a, int16_t b) { return hapl_check_range_i16(hapl_sub_i64((int64_t)a, (int64_t)b)); }
int16_t hapl_mul_i16(int16_t a, int16_t b) { return hapl_check_range_i16(hapl_mul_i64((int64_t)a, (int64_t)b)); }
int16_t hapl_div_i16(int16_t a, int16_t b) { return hapl_check_range_i16(hapl_div_i64((int64_t)a, (int64_t)b)); }
int16_t hapl_mod_i16(int16_t a, int16_t b) { return hapl_check_range_i16(hapl_mod_i64((int64_t)a, (int64_t)b)); }
uint16_t hapl_add_u16(uint16_t a, uint16_t b) { return hapl_check_range_u16(hapl_add_u64((uint64_t)a, (uint64_t)b)); }
uint16_t hapl_sub_u16(uint16_t a, uint16_t b) { return hapl_check_range_u16(hapl_sub_u64((uint64_t)a, (uint64_t)b)); }
uint16_t hapl_mul_u16(uint16_t a, uint16_t b) { return hapl_check_range_u16(hapl_mul_u64((uint64_t)a, (uint64_t)b)); }
uint16_t hapl_div_u16(uint16_t a, uint16_t b) { return hapl_check_range_u16(hapl_div_u64((uint64_t)a, (uint64_t)b)); }
uint16_t hapl_mod_u16(uint16_t a, uint16_t b) { return hapl_check_range_u16(hapl_mod_u64((uint64_t)a, (uint64_t)b)); }
int8_t hapl_add_i8(int8_t a, int8_t b) { return hapl_check_range_i8(hapl_add_i64((int64_t)a, (int64_t)b)); }
int8_t hapl_sub_i8(int8_t a, int8_t b) { return hapl_check_range_i8(hapl_sub_i64((int64_t)a, (int64_t)b)); }
int8_t hapl_mul_i8(int8_t a, int8_t b) { return hapl_check_range_i8(hapl_mul_i64((int64_t)a, (int64_t)b)); }
int8_t hapl_div_i8(int8_t a, int8_t b) { return hapl_check_range_i8(hapl_div_i64((int64_t)a, (int64_t)b)); }
int8_t hapl_mod_i8(int8_t a, int8_t b) { return hapl_check_range_i8(hapl_mod_i64((int64_t)a, (int64_t)b)); }
uint8_t hapl_add_u8(uint8_t a, uint8_t b) { return hapl_check_range_u8(hapl_add_u64((uint64_t)a, (uint64_t)b)); }
uint8_t hapl_sub_u8(uint8_t a, uint8_t b) { return hapl_check_range_u8(hapl_sub_u64((uint64_t)a, (uint64_t)b)); }
uint8_t hapl_mul_u8(uint8_t a, uint8_t b) { return hapl_check_range_u8(hapl_mul_u64((uint64_t)a, (uint64_t)b)); }
uint8_t hapl_div_u8(uint8_t a, uint8_t b) { return hapl_check_range_u8(hapl_div_u64((uint64_t)a, (uint64_t)b)); }
uint8_t hapl_mod_u8(uint8_t a, uint8_t b) { return hapl_check_range_u8(hapl_mod_u64((uint64_t)a, (uint64_t)b)); }

/* ---------- strings ---------- */

/* Owned string buffer: malloc on hosted builds (freeable by drop glue),
 * arena bump allocation when freestanding (drop is then a no-op). */
static char *hapl_str_buf(size_t n) {
#ifndef HAPL_FREESTANDING
    char *p = (char *)hapl_mem_alloc(n, 1u);
    if (p == NULL && n > 0) {
        hapl_fail("out of memory (string)");
    }
    hapl_alloc_total += (uint64_t)n;
    return p;
#else
    return (char *)hapl_alloc(n, 1u);
#endif
}

void hapl_drop_string(hapl_String *s) {
#ifndef HAPL_FREESTANDING
    if (s->cap > 0 && s->ptr != NULL) {
        hapl_mem_free(s->ptr);
    }
#else
    (void)s;
#endif
    s->ptr = NULL;
    s->len = 0;
    s->cap = 0;
}

void hapl_drop_buffer(void *ptr) {
#ifndef HAPL_FREESTANDING
    hapl_mem_free(ptr);
#else
    (void)ptr;
#endif
}

void *hapl_vec_grow(void *ptr, size_t len, size_t cap, size_t elem_size) {
    size_t ncap = cap == 0 ? 4u : cap * 2u;
#ifndef HAPL_FREESTANDING
    if (hapl_custom_alloc != NULL) {
        void *nb2 = hapl_mem_alloc(ncap * elem_size, 8u);
        if (ptr != NULL && len > 0) {
            memcpy(nb2, ptr, len * elem_size);
        }
        hapl_mem_free(ptr);
        hapl_alloc_total += (uint64_t)((ncap - cap) * elem_size);
        return nb2;
    }
    (void)len;
    void *nb = realloc(ptr, ncap * elem_size);
    if (nb == NULL && ncap * elem_size > 0) {
        hapl_fail("out of memory (vec grow)");
    }
    hapl_alloc_total += (uint64_t)((ncap - cap) * elem_size);
    return nb;
#else
    void *nb = hapl_alloc(ncap * elem_size, 8u);
    if (ptr != NULL && len > 0) {
        memcpy(nb, ptr, len * elem_size);
    }
    return nb;
#endif
}

static hapl_String hapl_str_borrow(const char *ptr, size_t len) {
    hapl_String s;
    s.ptr = (char *)ptr;
    s.len = len;
    s.cap = len;
    return s;
}

static hapl_String hapl_str_copy_n(const char *src, size_t len) {
    hapl_String s;
    char *buf = hapl_str_buf(len + 1u);
    if (len > 0) {
        memcpy(buf, src, len);
    }
    buf[len] = '\0';
    s.ptr = buf;
    s.len = len;
    s.cap = len + 1u;
    return s;
}

hapl_String hapl_str_from_cstr(const char *s) {
#ifdef HAPL_FREESTANDING
    return hapl_str_copy_n(s, hapl_strlen(s));
#else
    return hapl_str_copy_n(s, strlen(s));
#endif
}

hapl_String hapl_str_concat(hapl_String a, hapl_String b) {
    hapl_String s;
    char *buf = hapl_str_buf(a.len + b.len + 1u);
    if (a.len > 0) {
        memcpy(buf, a.ptr, a.len);
    }
    if (b.len > 0) {
        memcpy(buf + a.len, b.ptr, b.len);
    }
    buf[a.len + b.len] = '\0';
    s.ptr = buf;
    s.len = a.len + b.len;
    s.cap = a.len + b.len + 1u;
    return s;
}

bool hapl_str_equal(hapl_String a, hapl_String b) {
    if (a.len != b.len) {
        return false;
    }
    if (a.len == 0) {
        return true;
    }
    return memcmp(a.ptr, b.ptr, a.len) == 0;
}

int32_t hapl_str_cmp(hapl_String a, hapl_String b) {
    size_t n = a.len < b.len ? a.len : b.len;
    int c = n == 0 ? 0 : memcmp(a.ptr, b.ptr, n);
    if (c != 0) {
        return c;
    }
    if (a.len < b.len) {
        return -1;
    }
    if (a.len > b.len) {
        return 1;
    }
    return 0;
}

hapl_String hapl_to_string_u64(uint64_t v) {
    char tmp[32];
    size_t n = 0;
    size_t i;
    char *buf;
    hapl_String s;
    if (v == 0) {
        tmp[n++] = '0';
    } else {
        char rev[32];
        size_t rn = 0;
        while (v > 0) {
            rev[rn++] = (char)('0' + (int)(v % 10u));
            v /= 10u;
        }
        for (i = 0; i < rn; i++) {
            tmp[n++] = rev[rn - 1u - i];
        }
    }
    buf = hapl_str_buf(n + 1u);
    memcpy(buf, tmp, n);
    buf[n] = '\0';
    s.ptr = buf;
    s.len = n;
    s.cap = n + 1u;
    return s;
}

hapl_String hapl_to_string_i64(int64_t v) {
    if (v < 0) {
        uint64_t mag = ~(uint64_t)v + 1u;
        hapl_String digits = hapl_to_string_u64(mag);
        hapl_String sign = hapl_str_borrow("-", 1u);
        return hapl_str_concat(sign, digits);
    }
    return hapl_to_string_u64((uint64_t)v);
}

hapl_String hapl_to_string_f64(double v) {
#ifndef HAPL_FREESTANDING
    char tmp[64];
    int n = snprintf(tmp, sizeof(tmp), "%.17g", v);
    if (n < 0) {
        hapl_fail("float formatting failed");
    }
    return hapl_str_copy_n(tmp, (size_t)n);
#else
    (void)v;
    hapl_fail("Float64 to_string requires a hosted runtime (snprintf) in v1");
    return hapl_str_borrow("", 0u);
#endif
}

hapl_String hapl_to_string_f32(float v) {
    return hapl_to_string_f64((double)v);
}

hapl_String hapl_to_string_bool(bool v) {
    return v ? hapl_str_borrow("true", 4u) : hapl_str_borrow("false", 5u);
}

hapl_String hapl_to_string_char(uint32_t scalar) {
    char buf[4];
    size_t n = 0;
    char *out;
    hapl_String s;
    if (scalar > 0x10FFFFu || (scalar >= 0xD800u && scalar <= 0xDFFFu)) {
        hapl_fail("invalid Unicode scalar value");
    }
    if (scalar < 0x80u) {
        buf[n++] = (char)scalar;
    } else if (scalar < 0x800u) {
        buf[n++] = (char)(0xC0u | (scalar >> 6));
        buf[n++] = (char)(0x80u | (scalar & 0x3Fu));
    } else if (scalar < 0x10000u) {
        buf[n++] = (char)(0xE0u | (scalar >> 12));
        buf[n++] = (char)(0x80u | ((scalar >> 6) & 0x3Fu));
        buf[n++] = (char)(0x80u | (scalar & 0x3Fu));
    } else {
        buf[n++] = (char)(0xF0u | (scalar >> 18));
        buf[n++] = (char)(0x80u | ((scalar >> 12) & 0x3Fu));
        buf[n++] = (char)(0x80u | ((scalar >> 6) & 0x3Fu));
        buf[n++] = (char)(0x80u | (scalar & 0x3Fu));
    }
    out = hapl_str_buf(n + 1u);
    memcpy(out, buf, n);
    out[n] = '\0';
    s.ptr = out;
    s.len = n;
    s.cap = n + 1u;
    return s;
}

/* Case mapping: ASCII + Latin-1 supplement + Latin Extended-A, including
 * the length-changing special cases ß→SS, ſ→S, ı→I (upper) and İ→i̇
 * (lower, U+0069 U+0307). Two-pass so the output buffer is sized exactly. */
static hapl_String hapl_str_case(hapl_String s, bool upper) {
    size_t out_len = 0;
    size_t i = 0;
    size_t j;
    char *buf;
    hapl_String out;
    while (i < s.len) {
        unsigned char b0 = (unsigned char)s.ptr[i];
        if (b0 < 0x80u) {
            out_len += 1u;
            i += 1u;
            continue;
        }
        if (b0 >= 0xC2u && b0 <= 0xDFu && i + 1u < s.len &&
            ((unsigned char)s.ptr[i + 1u] & 0xC0u) == 0x80u) {
            uint32_t cp = ((uint32_t)(b0 & 0x1Fu) << 6u) |
                          (uint32_t)((unsigned char)s.ptr[i + 1u] & 0x3Fu);
            if (upper && cp == 0xDFu) {
                out_len += 2u; /* ß -> SS */
            } else if (upper && (cp == 0x17Fu || cp == 0x131u)) {
                out_len += 1u; /* ſ -> S, ı -> I */
            } else if (!upper && cp == 0x130u) {
                out_len += 3u; /* İ -> i + combining dot above */
            } else {
                out_len += 2u;
            }
            i += 2u;
            continue;
        }
        {
            size_t seq = (b0 >= 0xF0u) ? 4u : (b0 >= 0xE0u) ? 3u : (b0 >= 0xC0u) ? 2u : 1u;
            size_t k;
            for (k = 0; k < seq && i + k < s.len; k++) {
                out_len += 1u;
            }
            i += (k == 0 ? 1u : k);
        }
    }
    buf = hapl_str_buf(out_len + 1u);
    i = 0;
    j = 0;
    while (i < s.len) {
        unsigned char b0 = (unsigned char)s.ptr[i];
        if (b0 < 0x80u) {
            char c = (char)b0;
            if (upper && c >= 'a' && c <= 'z') {
                c = (char)(c - 'a' + 'A');
            }
            if (!upper && c >= 'A' && c <= 'Z') {
                c = (char)(c - 'A' + 'a');
            }
            buf[j++] = c;
            i += 1u;
            continue;
        }
        if (b0 >= 0xC2u && b0 <= 0xDFu && i + 1u < s.len &&
            ((unsigned char)s.ptr[i + 1u] & 0xC0u) == 0x80u) {
            unsigned char b1 = (unsigned char)s.ptr[i + 1u];
            uint32_t cp = ((uint32_t)(b0 & 0x1Fu) << 6u) | (uint32_t)(b1 & 0x3Fu);
            if (upper && cp == 0xDFu) {
                buf[j++] = 'S';
                buf[j++] = 'S';
            } else if (upper && cp == 0x17Fu) {
                buf[j++] = 'S';
            } else if (upper && cp == 0x131u) {
                buf[j++] = 'I';
            } else if (!upper && cp == 0x130u) {
                buf[j++] = 'i';
                buf[j++] = (char)0xCCu;
                buf[j++] = (char)0x87u;
            } else {
                uint32_t mapped = cp;
                if (upper) {
                    if (cp >= 0xE0u && cp <= 0xFEu && cp != 0xF7u) {
                        mapped = cp - 0x20u;
                    } else if (cp == 0xFFu) {
                        mapped = 0x178u;
                    } else if (cp == 0xB5u) {
                        mapped = 0x39Cu;
                    } else if (cp >= 0x101u && cp <= 0x17Du && (cp & 1u) == 1u && cp != 0x131u) {
                        mapped = cp - 1u;
                    }
                } else {
                    if (cp >= 0xC0u && cp <= 0xDEu && cp != 0xD7u) {
                        mapped = cp + 0x20u;
                    } else if (cp == 0x178u) {
                        mapped = 0xFFu;
                    } else if (cp == 0x39Cu) {
                        mapped = 0x3BCu;
                    } else if (cp >= 0x100u && cp <= 0x17Cu && (cp & 1u) == 0u && cp != 0x130u) {
                        mapped = cp + 1u;
                    }
                }
                buf[j++] = (char)(0xC0u | (mapped >> 6u));
                buf[j++] = (char)(0x80u | (mapped & 0x3Fu));
            }
            i += 2u;
            continue;
        }
        {
            size_t seq = (b0 >= 0xF0u) ? 4u : (b0 >= 0xE0u) ? 3u : (b0 >= 0xC0u) ? 2u : 1u;
            size_t k;
            for (k = 0; k < seq && i + k < s.len; k++) {
                buf[j++] = s.ptr[i + k];
            }
            i += (k == 0 ? 1u : k);
        }
    }
    buf[j] = '\0';
    out.ptr = buf;
    out.len = j;
    out.cap = out_len + 1u;
    return out;
}

hapl_String hapl_str_to_upper(hapl_String s) { return hapl_str_case(s, true); }
hapl_String hapl_str_to_lower(hapl_String s) { return hapl_str_case(s, false); }

const char *hapl_str_to_cstring(const hapl_String *s) {
    size_t i;
    char *buf;
    for (i = 0; i < s->len; i++) {
        if (s->ptr[i] == '\0') {
            hapl_fail("String contains interior NUL and cannot convert to CString");
        }
    }
    buf = (char *)hapl_alloc(s->len + 1u, 1u);
    if (s->len > 0) {
        memcpy(buf, s->ptr, s->len);
    }
    buf[s->len] = '\0';
    return buf;
}

void hapl_print(hapl_String s) {
#ifndef HAPL_FREESTANDING
    if (s.len > 0) {
        fwrite(s.ptr, 1u, s.len, stdout);
    }
    fflush(stdout);
#else
    if (hapl_write_hook != NULL) {
        hapl_write_hook(s.ptr, s.len);
    } else {
        hapl_fail("hapl_print in freestanding build without hapl_write_hook");
    }
#endif
}

void hapl_println(hapl_String s) {
    hapl_print(s);
    hapl_print(hapl_str_borrow("\n", 1u));
}

uint32_t hapl_str_char_at(hapl_String s, uint64_t byte_index) {
    size_t i;
    if (byte_index >= (uint64_t)s.len) {
        hapl_fail("string index out of bounds");
    }
    i = (size_t)byte_index;
    {
        unsigned char c0 = (unsigned char)s.ptr[i];
        if (c0 < 0x80u) {
            return (uint32_t)c0;
        }
        if ((c0 & 0xE0u) == 0xC0u && i + 1u < s.len) {
            return ((uint32_t)(c0 & 0x1Fu) << 6) | (uint32_t)((unsigned char)s.ptr[i + 1u] & 0x3Fu);
        }
        if ((c0 & 0xF0u) == 0xE0u && i + 2u < s.len) {
            return ((uint32_t)(c0 & 0x0Fu) << 12)
                | ((uint32_t)((unsigned char)s.ptr[i + 1u] & 0x3Fu) << 6)
                | (uint32_t)((unsigned char)s.ptr[i + 2u] & 0x3Fu);
        }
        if ((c0 & 0xF8u) == 0xF0u && i + 3u < s.len) {
            return ((uint32_t)(c0 & 0x07u) << 18)
                | ((uint32_t)((unsigned char)s.ptr[i + 1u] & 0x3Fu) << 12)
                | ((uint32_t)((unsigned char)s.ptr[i + 2u] & 0x3Fu) << 6)
                | (uint32_t)((unsigned char)s.ptr[i + 3u] & 0x3Fu);
        }
    }
    hapl_fail("string index is not at a UTF-8 scalar boundary");
    return 0;
}

hapl_VecStr hapl_runtime_args(int argc, char **argv) {
    hapl_VecStr out;
    int i;
    out.len = argc > 0 ? (size_t)argc : 0u;
    out.cap = out.len;
    if (out.len == 0) {
        out.ptr = (hapl_String *)hapl_alloc(sizeof(hapl_String), 8u);
        return out;
    }
#ifndef HAPL_FREESTANDING
    out.ptr = (hapl_String *)hapl_mem_alloc(out.len * sizeof(hapl_String), 8u);
    if (out.ptr == NULL && out.len > 0) {
        hapl_fail("out of memory (argv)");
    }
#else
    out.ptr = (hapl_String *)hapl_alloc(out.len * sizeof(hapl_String), 8u);
#endif
    for (i = 0; i < argc; i++) {
        out.ptr[i] = hapl_str_from_cstr(argv[i]);
    }
    return out;
}


/* ---------- filesystem / env / time (hosted implementations) ---------- */

#ifndef HAPL_FREESTANDING
#include <time.h>
#include <unistd.h>
#endif

hapl_RawBuffer hapl_fs_read_file(const char *path) {
    hapl_RawBuffer out;
    out.ptr = NULL;
    out.len = 0;
    out.err = 3;
#ifndef HAPL_FREESTANDING
    {
        FILE *f = fopen(path, "rb");
        unsigned char *buf = NULL;
        size_t len = 0;
        size_t cap = 0;
        if (f == NULL) {
            out.err = 1;
            return out;
        }
        for (;;) {
            unsigned char chunk[8192];
            size_t n = fread(chunk, 1u, sizeof(chunk), f);
            if (n == 0) {
                if (ferror(f)) {
                    fclose(f);
                    out.err = 3;
                    return out;
                }
                break;
            }
            if (len + n > cap) {
                size_t ncap = (len + n) * 2u + 8192u;
                unsigned char *nbuf = (unsigned char *)hapl_alloc(ncap, 1u);
                if (len > 0) {
                    memcpy(nbuf, buf, len);
                }
                buf = nbuf;
                cap = ncap;
            }
            memcpy(buf + len, chunk, n);
            len += n;
        }
        fclose(f);
        out.ptr = buf;
        out.len = len;
        out.err = 0;
        return out;
    }
#else
    (void)path;
    hapl_fail("hapl_fs_read_file requires a hosted runtime");
    return out;
#endif
}

int32_t hapl_fs_write_file(const char *path, const uint8_t *data, uint64_t len) {
#ifndef HAPL_FREESTANDING
    FILE *f = fopen(path, "wb");
    if (f == NULL) {
        return 3;
    }
    if (len > 0 && fwrite(data, 1u, (size_t)len, f) != (size_t)len) {
        fclose(f);
        return 3;
    }
    if (fclose(f) != 0) {
        return 3;
    }
    return 0;
#else
    (void)path;
    (void)data;
    (void)len;
    hapl_fail("hapl_fs_write_file requires a hosted runtime");
    return 3;
#endif
}

bool hapl_fs_exists(const char *path) {
#ifndef HAPL_FREESTANDING
#ifdef _WIN32
    return _access(path, 0) == 0;
#else
    return access(path, F_OK) == 0;
#endif
#else
    (void)path;
    hapl_fail("hapl_fs_exists requires a hosted runtime");
    return false;
#endif
}

hapl_EnvResult hapl_getenv2(const char *name) {
    hapl_EnvResult out;
    out.found = false;
    out.value = hapl_str_borrow("", 0u);
#ifndef HAPL_FREESTANDING
    {
        const char *v = getenv(name);
        if (v != NULL) {
            out.found = true;
            out.value = hapl_str_from_cstr(v);
        }
        return out;
    }
#else
    (void)name;
    hapl_fail("hapl_getenv2 requires a hosted runtime");
    return out;
#endif
}

hapl_String hapl_str_from_bytes(const uint8_t *ptr, uint64_t len_) {
    size_t len = (size_t)len_;
    hapl_String s;
    char *buf = hapl_str_buf(len + 1u);
    if (len > 0) {
        memcpy(buf, ptr, len);
    }
    buf[len] = '\0';
    s.ptr = buf;
    s.len = len;
    s.cap = len + 1u;
    return s;
}

hapl_String hapl_str_slice(hapl_String s, uint64_t lo, uint64_t hi) {
    if (lo > hi || hi > (uint64_t)s.len) {
        hapl_fail("string slice bounds out of range");
    }
    return hapl_str_copy_n(s.ptr + (size_t)lo, (size_t)(hi - lo));
}

int64_t hapl_time_now_ns(void) {
#ifndef HAPL_FREESTANDING
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
        hapl_fail("clock_gettime failed");
    }
    return (int64_t)ts.tv_sec * 1000000000LL + (int64_t)ts.tv_nsec;
#else
    hapl_fail("hapl_time_now_ns requires a hosted runtime");
    return 0;
#endif
}

void hapl_sleep_ms(int64_t ms) {
#ifndef HAPL_FREESTANDING
    if (ms <= 0) {
        return;
    }
#ifdef _WIN32
    Sleep((unsigned long)ms);
#else
    {
        struct timespec req;
        req.tv_sec = (time_t)(ms / 1000);
        req.tv_nsec = (long)((ms % 1000) * 1000000LL);
        while (nanosleep(&req, &req) != 0) {
            /* retry on EINTR */
        }
    }
#endif
#else
    (void)ms; /* freestanding: sleep is advisory and a no-op */
#endif
}

void hapl_thread_yield(void) {
#ifndef HAPL_FREESTANDING
#ifdef _WIN32
    SwitchToThread();
#else
    sched_yield();
#endif
#else
    /* freestanding: no cooperative hint available */
#endif
}

int64_t hapl_thread_self(void) {
#ifndef HAPL_FREESTANDING
#ifdef _WIN32
    return (int64_t)GetCurrentThreadId();
#else
    return (int64_t)(uintptr_t)pthread_self();
#endif
#else
    return 0;
#endif
}

#if defined(_WIN32) && !defined(HAPL_FREESTANDING)
uint64_t hapl_cpu_id(void) { return (uint64_t)GetCurrentProcessorNumber(); }
#elif defined(__GNUC__) || defined(__clang__)
__attribute__((weak)) uint64_t hapl_cpu_id(void) {
#ifndef HAPL_FREESTANDING
    return (uint64_t)(uintptr_t)pthread_self() % 64u;
#else
    return 0;
#endif
}
#else
uint64_t hapl_cpu_id(void) { return 0; }
#endif

#ifdef HAPL_FREESTANDING
#if defined(__GNUC__) || defined(__clang__)
__attribute__((weak)) void _chkstk_darwin(unsigned long size) { (void)size; }
#else
void _chkstk_darwin(unsigned long size) { (void)size; }
#endif
#endif

/* ---------- compact references + data stack (kernel foundation) ---------- */

static const unsigned char *hapl_compact_base = NULL;

void hapl_set_compact_base(const void *base) {
    hapl_compact_base = (const unsigned char *)base;
}

uint32_t hapl_compact_from_ptr(const void *p) {
    uintptr_t base = (uintptr_t)hapl_compact_base;
    uintptr_t addr = (uintptr_t)p;
    if (base == 0 || addr < base || addr - base > 0xFFFFFFFFu) {
        hapl_fail("compact pointer out of range");
    }
    return (uint32_t)(addr - base);
}

void *hapl_compact_to_ptr(uint32_t offset) {
    if (hapl_compact_base == NULL) {
        hapl_fail("compact base not set");
    }
    return (void *)(hapl_compact_base + offset);
}

static unsigned char *hapl_ds_base = NULL;
static size_t hapl_ds_cap = 0;
static size_t hapl_ds_top = 0;

void hapl_datastack_init(void *base, size_t capacity) {
    hapl_ds_base = (unsigned char *)base;
    hapl_ds_cap = capacity;
    hapl_ds_top = 0;
}

void *hapl_datastack_alloc(size_t size, size_t align) {
    size_t aligned;
    if (hapl_ds_base == NULL) {
        hapl_fail("data stack not initialized");
    }
    if (align == 0) {
        align = 1;
    }
    aligned = (hapl_ds_top + (align - 1)) & ~(align - 1);
    if (aligned > hapl_ds_cap || size > hapl_ds_cap - aligned) {
        hapl_fail("data stack overflow");
    }
    memset(hapl_ds_base + aligned, 0, size);
    hapl_ds_top = aligned + size;
    return hapl_ds_base + aligned;
}

size_t hapl_datastack_mark(void) { return hapl_ds_top; }

void hapl_datastack_rewind(size_t mark) {
    if (mark > hapl_ds_top) {
        hapl_fail("data stack rewind past top");
    }
    hapl_ds_top = mark;
}

void hapl_datastack_reset(void) { hapl_ds_top = 0; }

size_t hapl_datastack_used(void) { return hapl_ds_top; }

int64_t hapl_exit_app(int64_t code) {
#ifndef HAPL_FREESTANDING
    exit((int)code);
    return 0;
#else
    (void)code;
    hapl_fail("hapl_exit_app requires a hosted runtime");
    return 0;
#endif
}

hapl_String hapl_cwd(void) {
#ifndef HAPL_FREESTANDING
    char buf[4096];
    if (getcwd(buf, sizeof(buf)) == NULL) {
        hapl_fail("getcwd failed");
    }
    return hapl_str_from_cstr(buf);
#else
    hapl_fail("hapl_cwd requires a hosted runtime");
    {
        hapl_String empty;
        empty.ptr = NULL;
        empty.len = 0;
        empty.cap = 0;
        return empty;
    }
#endif
}


/* ---------- parsing / conversion ---------- */

hapl_F64Result hapl_parse_f64(hapl_String s) {
    hapl_F64Result out;
    out.found = false;
    out.value = 0.0;
#ifndef HAPL_FREESTANDING
    {
        char *copy = (char *)hapl_str_to_cstring(&s);
        char *end = NULL;
        double v = strtod(copy, &end);
        if (end != copy && end != NULL && *end == '\0') {
            out.found = true;
            out.value = v;
        }
        return out;
    }
#else
    (void)s;
    hapl_fail("hapl_parse_f64 requires a hosted runtime");
    return out;
#endif
}

hapl_I64Result hapl_parse_i64(hapl_String s) {
    hapl_I64Result out;
    out.found = false;
    out.value = 0;
#ifndef HAPL_FREESTANDING
    {
        char *copy = (char *)hapl_str_to_cstring(&s);
        char *end = NULL;
        long long v = strtoll(copy, &end, 10);
        if (end != copy && end != NULL && *end == '\0') {
            out.found = true;
            out.value = (int64_t)v;
        }
        return out;
    }
#else
    (void)s;
    hapl_fail("hapl_parse_i64 requires a hosted runtime");
    return out;
#endif
}

int32_t hapl_i64_to_i32(int64_t v) {
    return hapl_check_range_i32(v);
}

/* ---------- sockets ---------- */

#ifndef HAPL_FREESTANDING
#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#define close closesocket
#else
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>
#endif
#endif

int32_t hapl_socket_listen(int32_t port) {
#ifndef HAPL_FREESTANDING
#ifdef _WIN32
    {
        static int wsa_done = 0;
        if (!wsa_done) {
            WSADATA wsa;
            if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) {
                return -1;
            }
            wsa_done = 1;
        }
    }
#endif
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    int one = 1;
    struct sockaddr_in addr;
    if (fd < 0) {
        return -1;
    }
    (void)setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, (const void *)&one, (int)sizeof(one));
    addr.sin_family = AF_INET;
    addr.sin_port = htons((uint16_t)port);
    addr.sin_addr.s_addr = htonl(0x7F000001u); /* 127.0.0.1 */
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(fd);
        return -1;
    }
    if (listen(fd, 16) != 0) {
        close(fd);
        return -1;
    }
    return fd;
#else
    (void)port;
    hapl_fail("sockets require a hosted runtime");
    return -1;
#endif
}

int32_t hapl_socket_accept(int32_t listen_fd) {
#ifndef HAPL_FREESTANDING
    int fd = accept(listen_fd, NULL, NULL);
    return fd;
#else
    (void)listen_fd;
    hapl_fail("sockets require a hosted runtime");
    return -1;
#endif
}

hapl_RawBuffer hapl_conn_read(int32_t fd, uint64_t cap_) {
    hapl_RawBuffer out;
    out.ptr = NULL;
    out.len = 0;
    out.err = 3;
#ifndef HAPL_FREESTANDING
    {
        size_t cap = (size_t)cap_;
        unsigned char *buf = (unsigned char *)hapl_alloc(cap + 1u, 1u);
        ssize_t n = recv(fd, (char *)buf, (int)cap, 0);
        if (n < 0) {
            out.err = 3;
            return out;
        }
        out.ptr = buf;
        out.len = (size_t)n;
        out.err = 0;
        return out;
    }
#else
    (void)fd;
    (void)cap_;
    hapl_fail("sockets require a hosted runtime");
    return out;
#endif
}

int32_t hapl_conn_write(int32_t fd, const uint8_t *data, uint64_t len_) {
#ifndef HAPL_FREESTANDING
    size_t len = (size_t)len_;
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = send(fd, (const char *)(data + sent), (int)(len - sent), 0);
        if (n <= 0) {
            return -1;
        }
        sent += (size_t)n;
    }
    return 0;
#else
    (void)fd;
    (void)data;
    (void)len_;
    hapl_fail("sockets require a hosted runtime");
    return -1;
#endif
}

void hapl_conn_close(int32_t fd) {
#ifndef HAPL_FREESTANDING
    close(fd);
#else
    (void)fd;
#endif
}


/* ---------- process capture / threads (hosted) ---------- */

hapl_RawBuffer hapl_run_capture(const char *cmdline) {
    hapl_RawBuffer out;
    out.ptr = NULL;
    out.len = 0;
    out.err = 3;
#ifndef HAPL_FREESTANDING
    {
        FILE *f = popen(cmdline, "r");
        unsigned char *buf = NULL;
        size_t len = 0;
        size_t cap = 0;
        int status;
        if (f == NULL) {
            return out;
        }
        for (;;) {
            unsigned char chunk[8192];
            size_t n = fread(chunk, 1u, sizeof(chunk), f);
            if (n == 0) {
                break;
            }
            if (len + n > cap) {
                size_t ncap = (len + n) * 2u + 8192u;
                unsigned char *nbuf = (unsigned char *)hapl_alloc(ncap, 1u);
                if (len > 0) {
                    memcpy(nbuf, buf, len);
                }
                buf = nbuf;
                cap = ncap;
            }
            memcpy(buf + len, chunk, n);
            len += n;
        }
        status = pclose(f);
        out.ptr = buf;
        out.len = len;
        /* err carries the child exit status (0 = success) */
#ifdef _WIN32
        out.err = status == -1 ? 3 : (int32_t)status;
#else
        out.err = status == -1 ? 3 : (status == 0 ? 0 : (WIFEXITED(status) ? WEXITSTATUS(status) : 3));
#endif
        return out;
    }
#else
    (void)cmdline;
    hapl_fail("hapl_run_capture requires a hosted runtime");
    return out;
#endif
}

#ifndef HAPL_FREESTANDING
#include <pthread.h>
#ifndef _WIN32
#include <sys/wait.h>
#endif
typedef struct hapl_ThreadBox {
    void *env;
    int64_t (*fn)(void *);
    int64_t result;
} hapl_ThreadBox;
static void *hapl_thread_trampoline(void *arg) {
    hapl_ThreadBox *box = (hapl_ThreadBox *)arg;
    box->result = box->fn(box->env);
    return NULL;
}
#endif

int64_t hapl_thread_spawn(void *env, int64_t (*fn)(void *)) {
#ifndef HAPL_FREESTANDING
    hapl_ThreadBox *box = (hapl_ThreadBox *)hapl_mem_alloc(sizeof(hapl_ThreadBox), 8u);
    pthread_t th;
    if (box == NULL) {
        hapl_fail("out of memory (thread box)");
    }
    box->env = env;
    box->fn = fn;
    box->result = 0;
    if (pthread_create(&th, NULL, hapl_thread_trampoline, box) != 0) {
        hapl_mem_free(box);
        hapl_fail("pthread_create failed");
    }
    /* stash box pointer in the high word via a side table is overkill:
       encode (handle) by returning the pthread_t cast; join needs the
       box — recover it by storing box pointer in a global map keyed by
       pthread_t is not portable. Instead: leak-free approach below. */
    {
        /* We return the box pointer; join treats handle as box pointer
           when spawned through this API. pthread_t itself is detached
           via pthread_detach in join using the stored thread id. */
        box->result = 0;
        /* store pthread_t in a heap side field via result slot reuse:
           we keep the thread id in the box's first bytes is unsafe;
           use a static registry (small, fixed size). */
        extern int64_t hapl_thread_registry_ids[64];
        extern void *hapl_thread_registry_boxes[64];
        extern uint64_t hapl_thread_registry_count;
        uint64_t idx = hapl_thread_registry_count % 64u;
        hapl_thread_registry_ids[idx] = (int64_t)(uintptr_t)th;
        hapl_thread_registry_boxes[idx] = box;
        hapl_thread_registry_count++;
        return (int64_t)(uintptr_t)th;
    }
#else
    (void)env;
    (void)fn;
    hapl_fail("threads require a hosted runtime");
    return 0;
#endif
}

#ifndef HAPL_FREESTANDING
int64_t hapl_thread_registry_ids[64];
void *hapl_thread_registry_boxes[64];
uint64_t hapl_thread_registry_count = 0;
#endif

int64_t hapl_thread_join(int64_t handle) {
#ifndef HAPL_FREESTANDING
    {
        uint64_t i;
        for (i = 0; i < 64u; i++) {
            if (hapl_thread_registry_ids[i] == handle && hapl_thread_registry_boxes[i] != NULL) {
                hapl_ThreadBox *box = (hapl_ThreadBox *)hapl_thread_registry_boxes[i];
                pthread_t th = (pthread_t)(uintptr_t)handle;
                int64_t result;
                (void)pthread_join(th, NULL);
                result = box->result;
                hapl_thread_registry_boxes[i] = NULL;
                hapl_thread_registry_ids[i] = 0;
                hapl_mem_free(box);
                return result;
            }
        }
        hapl_fail("hapl_thread_join: unknown thread handle");
        return 0;
    }
#else
    (void)handle;
    hapl_fail("threads require a hosted runtime");
    return 0;
#endif
}
