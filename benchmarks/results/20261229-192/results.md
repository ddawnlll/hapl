# Benchmark results (raw)

- scale: 1 (default mode: fib 30*scale, sum 1..1e6*scale, vec 1e5*scale; semantic/contracts/alloc modes use scale 1 here)
- runs per runtime measurement: 3 (median reported); compile/startup: 3-5 runs
- haplc check (startup) median: 9.41 ms over 5 runs

## Correctness
- default: outputs MATCH
- semantic: outputs MATCH
- contracts: outputs MATCH
- alloc: outputs MATCH

## Compile times (median ms)

| measurement | HAPL (haplc -O2) | C (cc -O2) |
|---|---|---|
| cold build | 211.45 | 59.13 |
| incremental rebuild (same out dir) | 206.51 | 60.54 |

## Runtime per mode (median ms; ratio = HAPL/C, >1 means HAPL slower)

| mode | HAPL | C | ratio |
|---|---|---|---|
| default | 4.13 | 1.80 | 2.29x |
| semantic | 5.27 | 1.67 | 3.15x |
| contracts | 17.55 | 3.31 | 5.31x |
| alloc | 2.45 | 1.81 | 1.35x |

## Memory / allocation (alloc mode, scale 1)

- peak RSS raw ru_maxrss: HAPL 2244608, C 2228224 (units are OS rusage units: KiB on Linux, bytes on macOS)
- reported allocation bytes: HAPL 1048811 (hapl_alloc_total_bytes: arena+malloc accounting), C 2097120 (bench-local realloc growth counter) — definitions differ; compare only as order-of-magnitude
- binary sizes: HAPL 61400 bytes, C 33784 bytes

Notes: semantic mode = opaque Seconds make/add loop (abstraction overhead vs plain int64 in C).
contracts mode = divide loop with a runtime contract check (HAPL) vs an explicit branch (C),
plus the same loop unchecked printed as nocontracts= for the check overhead within HAPL.
