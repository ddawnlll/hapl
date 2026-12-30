# Benchmark results (raw)

- scale: 1 (default mode: fib 30*scale, sum 1..1e6*scale, vec 1e5*scale; semantic/contracts/alloc modes use scale 1 here)
- runs per runtime measurement: 3 (median reported); compile/startup: 3-5 runs
- haplc check (startup) median: 15.11 ms over 5 runs

## Correctness
- default: outputs MATCH
- semantic: outputs MATCH
- contracts: outputs MATCH
- alloc: outputs MATCH

## Compile times (median ms)

| measurement | HAPL (haplc -O2) | C (cc -O2) |
|---|---|---|
| cold build | 337.16 | 103.45 |
| incremental rebuild (same out dir) | 309.80 | 72.74 |

## Runtime per mode (median ms; ratio = HAPL/C, >1 means HAPL slower)

| mode | HAPL | C | ratio |
|---|---|---|---|
| default | 5.52 | 2.71 | 2.04x |
| semantic | 7.01 | 2.56 | 2.74x |
| contracts | 20.47 | 4.18 | 4.90x |
| alloc | 3.05 | 3.14 | 0.97x |

## Memory / allocation (alloc mode, scale 1)

- peak RSS raw ru_maxrss: HAPL 2244608, C 2228224 (units are OS rusage units: KiB on Linux, bytes on macOS)
- reported allocation bytes: HAPL 1048673 (hapl_alloc_total_bytes: arena+malloc accounting), C 2097120 (bench-local realloc growth counter) — definitions differ; compare only as order-of-magnitude
- binary sizes: HAPL 59672 bytes, C 33784 bytes

Notes: semantic mode = opaque Seconds make/add loop (abstraction overhead vs plain int64 in C).
contracts mode = divide loop with a runtime contract check (HAPL) vs an explicit branch (C),
plus the same loop unchecked printed as nocontracts= for the check overhead within HAPL.
