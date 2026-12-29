/* baseline.c — same computations as bench.hapl, plain C17. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int64_t fib(int64_t n) {
    int64_t a = 0, b = 1, i = 0, t;
    while (i < n) { t = a + b; a = b; b = t; i++; }
    return a;
}

static int64_t sum_loop(int64_t n) {
    int64_t total = 0, i;
    for (i = 1; i <= n; i++) total += i;
    return total;
}

static uint64_t alloc_bytes_counter = 0;

static uint64_t vec_bench(uint64_t n) {
    uint64_t *xs = NULL;
    uint64_t cap = 0, len = 0, i, total = 0;
    for (i = 0; i < n; i++) {
        if (len == cap) {
            cap = cap == 0 ? 4 : cap * 2;
            xs = (uint64_t *)realloc(xs, cap * sizeof(uint64_t));
            alloc_bytes_counter += cap * sizeof(uint64_t);
        }
        xs[len++] = i;
    }
    for (i = 0; i < len; i++) total += xs[i];
    free(xs);
    return total;
}

typedef struct { int64_t v; } Seconds;

static int64_t semantic_bench(int64_t n) {
    Seconds s;
    int64_t i;
    s.v = 0;
    for (i = 0; i < n; i++) {
        Seconds one;
        one.v = 1;
        s.v = s.v + one.v;
    }
    return s.v;
}

static int64_t div_checked(int64_t a, int64_t b) {
    if (b == 0) abort();
    return a / b;
}

static int64_t div_plain(int64_t a, int64_t b) {
    return a / b;
}

int main(int argc, char **argv) {
    int64_t scale = 1;
    const char *mode = "";
    if (argc >= 2) {
        char *end = NULL;
        long long v = strtoll(argv[1], &end, 10);
        if (end != argv[1] && *end == '\0') {
            scale = v;
        } else {
            mode = argv[1];
        }
    }
    if (argc >= 3) {
        scale = strtoll(argv[2], NULL, 10);
    }
    if (strcmp(mode, "semantic") == 0) {
        printf("semantic=%lld\n", (long long)semantic_bench(2000000 * scale));
    } else if (strcmp(mode, "contracts") == 0) {
        int64_t checked_sum = 0, plain_sum = 0, i;
        for (i = 1; i <= 2000000 * scale; i++) {
            int64_t d = i % 7 + 1;
            checked_sum += div_checked(i * 10, d);
            plain_sum += div_plain(i * 10, d);
        }
        printf("contracts=%lld\nnocontracts=%lld\n",
               (long long)checked_sum, (long long)plain_sum);
    } else if (strcmp(mode, "alloc") == 0) {
        uint64_t total = vec_bench((uint64_t)(100000 * scale));
        printf("alloc=%llu vec=%llu\n",
               (unsigned long long)alloc_bytes_counter,
               (unsigned long long)total);
    } else if (mode[0] == '\0') {
        printf("fib=%lld sum=%lld vec=%llu\n",
               (long long)fib(30 * scale),
               (long long)sum_loop(1000000 * scale),
               (unsigned long long)vec_bench((uint64_t)(100000 * scale)));
    } else {
        fprintf(stderr, "usage: bench [scale|semantic|contracts|alloc] [scale]\n");
        return 2;
    }
    return 0;
}
