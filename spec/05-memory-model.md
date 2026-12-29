# 5. Memory Model

Status: proposed (ADR-0004). Evidence: `research/memory-model.md`.
This is the normative statement tasks 5 (analysis) and 6 (C backend) implement.

## 5.1 Values and ownership

- Every value has exactly one owner at any time. Locals own their contents;
  heap-backed parts (String buffers, Vec storage, recursive enum payloads,
  closure environments) are owned by their containing value.
- Passing a value as an argument **moves** it if the source is dead after the call,
  otherwise **copies** it. Assignment and `with` follow the same rule. The compiler
  decides via single-function liveness analysis; users may force `move(expr)` /
  `copy(expr)` where the choice matters. There is no implicit sharing and no
  reference counting in v1; cycles are unrepresentable in safe code.
- `bind mut x` permits assignment to `x`; immutable bindings reject assignment
  at compile time. Mutable aliasing exists only through `inout` (§5.3).

## 5.2 Regions (the only safe-heap lifetime)

- Allocation in safe code goes into the **current region**: a lexical arena.
  Each function has an implicit current region; a `region { … }` block creates a
  child region, freed wholesale at block exit.
- A reference (slice, string view, enum payload pointer, closure env) may only
  point into a region that lexically outlives the reference's use. Region identity
  is inferred from nesting — **never annotated** in source.
- The value of a `region` block may be **adopted** by the enclosing region (ownership
  transfer of its allocation, e.g. a returned `Vec`); any other reference into the
  exiting region is a compile error (no lifetime solver needed: nesting is lexical).
- Documents the accepted failure mode: a function-lived region accumulates until
  return if a loop allocates into it. Mitigation is inner `region` blocks; a lint
  (`HAPL_REGION_LOOP_GROWTH`) warns on allocation inside loops into an outer region.
- Drop glue: leaving any scope (normal, `return`, `break`, match exit) runs emitted
  per-type `drop` functions in reverse declaration order before region free.
  `drop` closes owned resources (files, handles) — it does not free region memory.

## 5.3 Mutable projections (`inout`)

- `inout` is a parameter mode and a call-site marker: `bump(inout counter)`.
  During the call, the projected part of the value is exclusively accessible to the
  callee; the caller cannot touch it (the `inout` value is inaccessible elsewhere
  for the call's duration). Projections compose (`inout acct.balance`).
- A projection cannot be stored, returned, captured by an escaping closure, or
  passed onward except as another `inout` argument to a direct call.
- Two projections in one call must be syntactically disjoint paths
  (`f(inout x.a, inout x.b)` ok; `f(inout x, inout x.a)` is an error).
- There are no `&T`/`&mut T` reference types in safe code. Read access to owned
  state is by copy/move or by read-only calling convention on the value itself.

## 5.4 Closures

Captures are by value (copied or moved into the closure environment, allocated in
the current region). Mutable capture (`inout` capture) is allowed only when the
closure provably does not escape its creating function (lexical, immediately called
or stored in a local and dropped before exit). Escaping closures own their
environment and the region/allocator handle it lives in — visibly, in their type.

## 5.5 Allocation failure

Allocating operations return `Result[T, AllocError]` (or propagate it with `?`).
Library code never aborts on allocation failure; cleanup (drop glue + region unwind)
runs on the failure path. Freestanding embedders may install a panicking allocator
inside `unsafe` — the only sanctioned abort path.

## 5.6 Strings, slices, arrays

- `String` is an owned UTF-8 buffer (ptr+len+capacity in its owning value).
  String literals are static. `&str`-like views do not exist; a function needing
  read-only text takes `String` by move/copy or a slice `[Char]`/byte slice `[UInt8]`
  projection. UTF-8 validation happens at construction (`make`-style in core).
- `[T]` is a slice view (ptr+len) into an array/Vec/String bytes, valid only within
  its region and while the base value is alive and not moved-from. Indexing `xs[i]`
  is bounds-checked: proven-in-range ⇒ bare, else runtime trap check (04 policies apply).
  Fallible access is `xs.get(i) -> Optional[T]`.
- `[T; N]` fixed arrays are inline storage. `Vec[T]` is a growable region-allocated
  buffer (stdlib). No null-terminated C strings in safe code (§6 FFI).

## 5.7 `unsafe` and raw pointers

`unsafe { … }` blocks and `*const T` / `*mut T` types exit this model:
arbitrary aliasing, pointer arithmetic, uninitialised memory, and FFI calls live
there and only there. Safe code cannot dereference raw pointers, forge references,
or call `extern` functions. Every `unsafe` block is a named audit point: the
compiler can list them (`hapl query unsafe`), and CI lints their size/count.
This section is the *entire* safety boundary story — if the analysis has a bug,
it is in §5.3 disjointness or §5.1 liveness; both are local and test-heavy (§9).
