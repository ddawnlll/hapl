# TypeScript interop (not implemented)

There is no TypeScript/JavaScript interop in HAPL v1. This page exists
so the absence is explicit:

- Foreign interop is C FFI only: `extern "symbol"` declarations over
  the C ABI (spec §6.4), demonstrated in `examples/ffi-demo.hapl`.
- Compiled output is C17 (generated `.c`/`.h` per module), intended
  for embedding in C/C++/Rust/Go programs, not browsers.

If a JS/TS target is ever pursued it needs an RFC covering the memory
model (spec §5) first: HAPL ownership does not map onto GC heaps
without an explicit boundary design.
