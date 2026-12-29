# ADR-0005: Portable C17 backend; checked arithmetic; freestanding-first runtime

Status: implemented (2026-12-29) — MLIR + C17 emitter + runtime in compiler/src/mlir.rs, cgen.rs, compiler/runtime/; conformance: tests/codegen.rs (cc/clang/gcc differential in tests/hardening.rs).
"C11 or C17" choice: **C17 ISO mode, restricted to the portable subset below**
(C17 toolchains — GCC/Clang, MSVC `/std:c17` — are the reach target; no GNU extensions).

## Decision (proposed)

- One `.c`/`.h` pair per HAPL module plus a small `hapl_runtime.{c,h}`. Generated C is
  deterministic, readable, commented with HAPL spans, and uses `#line` with relative
  paths. Users can emit C without compiling it (`--emit-c`).
- **No UB for safe programs:** signed-overflow/div/shift/bounds are lowered to portable
  checked helpers (unsigned arithmetic + pre-range checks, `static inline` in the runtime
  header). Bare signed ops are emitted only where Tier-1 contract proof establishes the
  range, with a comment citing the proof. No `-fwrapv` reliance, no `__builtin_*_overflow`.
- Defined evaluation order via statement temporaries; no `restrict`, no cast type-punning,
  no bit-fields, no pointer tagging. Tagged unions are explicit structs; closures and
  slices/strings are fat structs; generics are monomorphised with `hapl__` mangling and
  `<stdint.h>` fixed-width types; `_Static_assert` layout guards per target.
- Contract/panic failure goes through a `hapl_fail(span_id)` hook (hosted: `abort()`;
  freestanding: embedder hook or trap loop). No `setjmp/longjmp`. No comptime in C:
  compile-time evaluation happens in the Rust compiler; C sees only constants.
- Runtime is freestanding-first: core depends only on `<stddef.h> <stdint.h> <limits.h>
  <stdbool.h>` (+ self-supplied `memcpy/memset/memmove` when libc is absent); hosted libc
  is an optional layer. No `printf`/`malloc` in core code.
- CI matrix: GCC + Clang `-std=c17 -Wall -Wextra -Werror -Wpedantic` with UBSan/ASan
  (`-fno-sanitize-recover=all`) as *test oracle*; MSVC `/std:c17 /W4 /WX`. Sanitizers are
  never the production correctness argument (absent on MSVC).

## Rejected

GNU11-by-default (V's path); relying on `-fwrapv`/`-fno-strict-aliasing`; a QBE-style
second backend in v1; single-file amalgamation (kills incremental C builds and agent
navigation); exposing HAPL struct layouts across FFI without an explicit `repr(C)` opt-in.

## Consequences / risks

Checked arithmetic costs a branch per op at `-O0` (mitigated by inlining). Remaining ABI
divergence (struct passing, `long` width) is mitigated by fixed-width types and layout
asserts, not eliminated — stated honestly in the spec's implementation-defined section.
