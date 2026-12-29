# Testing

Two layers, both runnable without network or services:

- `haplc test` runs `test` abstractions in testing modules
  (`std/testing` assertion helpers), with `--json` output matching
  the diagnostic schema (spec §7).
- The compiler's own suite (`cargo test` in `compiler/`) covers
  frontend, typechecker, contracts, memory, codegen, stdlib
  end-to-end programs, validation programs (real CLI/HTTP/JSON
  workloads), hardening (mutation fuzz, sanitizer parity,
  cross-toolchain differential runs), and formatter idempotence.

Programs under test import `std/testing` explicitly; assertions
failure-report through the same structured diagnostics as type errors,
so agents and CI consume one format.
