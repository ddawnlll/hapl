# Benchmark results (raw)

- scale: 1 (fib 30*scale, sum 1..1e6*scale, vec 1e5*scale)
- runs per binary: 3 (median reported)
- haplc check median: 7.8 ms over 5 runs

| program | binary bytes | median ms | min ms | max ms |
|---|---|---|---|---|
| HAPL bench.hapl (-O2) | 42808 | 4.16 | 3.95 | 4.44 |
| C baseline.c (-O2) | 33608 | 1.83 | 1.77 | 2.02 |

Generated C for bench.hapl is preserved next to this file's build
artifacts when run with `haplc emit-c` (see compiler/hapl_build).
