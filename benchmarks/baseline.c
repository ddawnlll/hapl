/* baseline.c — same computations as bench.hapl, plain C17. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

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

static uint64_t vec_bench(uint64_t n) {
    uint64_t *xs = NULL;
    uint64_t cap = 0, len = 0, i, total = 0;
    for (i = 0; i < n; i++) {
        if (len == cap) {
            cap = cap == 0 ? 4 : cap * 2;
            xs = (uint64_t *)realloc(xs, cap * sizeof(uint64_t));
        }
        xs[len++] = i;
    }
    for (i = 0; i < len; i++) total += xs[i];
    free(xs);
    return total;
}

int main(int argc, char **argv) {
    int64_t scale = 1;
    if (argc >= 2) scale = strtoll(argv[1], NULL, 10);
    printf("fib=%lld sum=%lld vec=%llu\n",
           (long long)fib(30 * scale),
           (long long)sum_loop(1000000 * scale),
           (unsigned long long)vec_bench((uint64_t)(100000 * scale)));
    return 0;
}
