# ADR-0004: Value ownership + lexical regions + mutable projections

Status: implemented as conservative fresh-owned drop glue + region/inout checks (2026-12-29); transferred/copied values are leak-safe by design (documented in spec §5). Conformance: tests/memory.rs + codegen drop test under ASan.

## Decision (proposed)

HAPL's memory model is **not** Rust's borrow checker, **not** Zig's discipline-only
allocators, and not a GC. It is:

1. **Values own their contents.** Locals are stack-resident; heap parts have one owner.
   `with`/assignment produces a new value: move if the source is dead, copy otherwise
   (simple local liveness — no loan analysis). No implicit sharing, no refcounting in v1.
2. **Lexical regions are the only heap lifetime in safe code.** A region (arena) handle
   is the current allocation context; regions free wholesale at lexical exit. References
   can only point into a lexically-outliving region — inferred from nesting, never annotated.
3. **Mutable aliasing only as a transient projection** (`inout`-style): one call mutates
   part of an owned value; the projection cannot be stored, returned, or captured by an
   escaping closure. Disjointness (`f(&x.a, &x.b)`) is checked syntactically on paths.
4. **Returns:** owned values (move-out of dead locals) or read-only projections of
   arguments. Pointer-to-local is unrepresentable.
5. **Closures capture by value** (environment allocated in the current region, visibly);
   mutable capture only for provably non-escaping closures.
6. **Allocator is explicit in the ABI** (small C vtable struct threaded through allocating
   calls, inferred not annotated). Allocation failure returns `Result[T, AllocError]`;
   no exceptions, no abort-in-library. Freestanding default: bump arena over user buffer.
7. **`unsafe` blocks and raw pointers** exit the model explicitly; all FFI lives there.

Deterministic destruction: compiler-emitted per-type `drop` glue runs on every scope
exit (including early returns) in reverse declaration order.

## Rejected

Rust ownership/borrowck (implementation + annotation cost; Polonius-scale analysis);
generational fat references (Vale — ABI/runtime cost); global linearity (Austral —
consume-and-return fights `with`/pipelines); Perceus refcounting (Koka — runtime counters,
cycles); Go-style escape analysis as the safety argument (optimisation only).

## Consequences / accepted failure modes

Function-lived regions can leak in loops — mitigated by inner `region` blocks + lint.
Value semantics can copy large abstractions — mitigated by move-if-dead and explicit
`move`; no hidden copy-on-write in v1. The two load-bearing analyses (projection
disjointness, move-if-dead) are local to one function body and must be heavily tested;
a bug there voids safe-code safety, so `unsafe` stays small and auditable.
