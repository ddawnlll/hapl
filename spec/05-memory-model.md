# 5. Memory Model

Status: implemented with documented v1 deviations (see §5.2/§5.5 notes, 2026-12-29) — ADR-0004 ratified; conformance: compiler/tests/memory.rs.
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
- Drop glue (implemented conservative subset): leaving a scope (normal,
  `return`, `break`/`continue`, match-arm exit) runs emitted per-type
  `hapl_drop_<Type>` functions, in reverse declaration order, **only for
  fresh-owned locals that were never transferred into an aliasing
  position** (never returned, captured, stored into aggregates, or
  assigned over; arguments to the print family and to runtime `hapl_*`
  externs — which read but do not retain — do not count as transfers).
  String/Vec buffers of such locals are freed (hosted malloc/realloc)
  or no-ops (freestanding arena). Reassigning a fresh-owned local frees
  its previous buffer after the new value is evaluated (which may read
  it), making the local the owner of the new value. A fresh-owned local
  whose only use is as an argument to a top-level function whose
  corresponding parameter provably does not escape (never returned,
  stored, captured, or passed onward to an escaping parameter) is freed
  right after the call. Values transferred into returns, aggregates,
  closures, or escaping callee parameters are leak-safe by design and
  relied on region teardown at process exit — they are NOT freed, which
  is the documented v1 deviation from full RAII. `drop` closes owned resources
  (files, handles) via the same generated functions when typed so.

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

Allocating operations trap via `hapl_fail` on out-of-memory (hosted
malloc failure / freestanding arena exhaustion): the runtime allocator
never returns an `AllocError` in v1. `Result`-level errors surface only
at API boundaries that can fail recoverably (e.g. file I/O), and library
code never aborts on *recoverable* failures (I/O, parse, generation
allocation handled by callers via `?`). Freestanding embedders may install
a panicking allocator inside `unsafe` — the only sanctioned abort path.

**Allocator interface (normative).** The runtime storage allocator is
replaceable as a whole through the C ABI (`hapl_set_allocator` /
`hapl_reset_allocator`, spec §8.4): when a custom allocator is installed,
`hapl_alloc` storage and all value-storage allocations (string buffers,
vec buffers) route through it, and a NULL return traps via `hapl_fail`.
The default allocator is malloc-backed slabs on hosted builds and the
bump arena when freestanding; slab/arena substrate allocations
themselves are part of the default allocator and are not routed.
`std/alloc` values remain arena-domain handles (default-arena
accounting/reset). A HAPL-level custom-allocator installer arrives with
raw pointers (unsafe low-level work); until then custom allocators are
installed from C.

**Trap handlers (normative).** `hapl_fail` first invokes the installed
trap handler (`hapl_set_trap_handler` from C, or `std/trap`'s
`set_trap_handler` from HAPL) with a borrowed, non-retained view of the
trap message, without allocating. If the handler returns, the default
trap action still runs (hosted: message to stderr and abort;
freestanding: halt loop), so handlers that must stop execution should
not return (§5.5 handlers are not a recovery mechanism).

## 5.5a Allocation-free verification

The `allocation_free` / `alloc_budget` clauses (syntax and states in
§4.1a) are verified against this memory model: every construct the
model counts as allocating (owned string/vec buffer creation,
concatenation/interpolation results, closure environments, calls into
non-verified code) is an allocation site for the verifier. Because the
verifier is conservative, some programs that would not allocate at
run time are still rejected; the converse never happens — a function
accepted as `allocation_free` performs no allocation on any path,
including early returns and match exits (deterministic cleanup of its
non-owning locals is then trivially satisfied).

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
or use volatile/inline-assembly intrinsics. Every `unsafe` block is a named audit point: `haplc query unsafe` lists them for audit.
This section is the *entire* safety boundary story — if the analysis has a bug,
it is in §5.3 disjointness or §5.1 liveness; both are local and test-heavy (§9).

## 5.7a Raw-pointer surface, volatile MMIO, inline assembly

The raw-pointer surface (all of it gated by `unsafe` where it can
dereference, write, or compute addresses unsafely):

- `&place` produces `*const T` and `&mut place` produces `*mut T`
  (desugared `addr_of` / `addr_of_mut` intrinsics; the operand must be
  a place: local, field, or index). `&` alone is safe; `&mut` requires
  `unsafe`.
- `*ptr` reads through a raw pointer (desugared `read_ptr`);
  `write_ptr(ptr, value)` stores through a `*mut`. Both require
  `unsafe`. Field access through a pointer (`ptr.field`) is likewise
  `unsafe`-gated.
- Pointer arithmetic: `ptr + int` / `ptr - int` / `int + ptr` yield the
  pointer type; `ptr - ptr` yields `Int64` element count. All require
  `unsafe`; other shapes are `HAPL_TYPE_BAD_POINTER_OPERAND`.
- Volatile MMIO: `volatile_write(ptr, value)` / `volatile_read(ptr)`
  generate genuinely volatile C accesses (`(*(volatile T*)p)`), never
  elided or merged by the optimiser, and require `unsafe`.
- Inline assembly: `asm("template", operands...)` requires `unsafe`
  and a string-literal template (`HAPL_ASM_TEMPLATE_NOT_LITERAL`);
  remaining operands must be scalar or raw-pointer values
  (`HAPL_ASM_BAD_OPERAND`) and are passed as `"r"`-constraint inputs
  (`%0`, `%1`, … in the template) with an implicit `"memory"` clobber.
  Output operands are not supported in v1. GNU-style
  `__asm__ volatile` is emitted, so inline assembly is supported on
  gcc/clang targets; MSVC `cl` builds using `asm` fail at the C
  compile step (documented limitation).
- Audit: `haplc query unsafe <file>` lists every `unsafe` block with
  file:line:col and enclosing declaration.

## 5.8 Atomics, thread-local storage, per-CPU data, callbacks

Atomics operate on raw pointers inside `unsafe` (except the fence):

- `atomic_load(ptr, order) -> T`, `atomic_store(ptr, value, order)`,
  `atomic_add(ptr, delta, order) -> old T` (integer targets only),
  `atomic_compare_exchange(ptr, inout expected, desired, order) -> Bool`.
- `atomic_thread_fence(order)` is safe anywhere (it touches no memory
  through a pointer).
- `order` is a `MemoryOrder` (`std/core`: `Relaxed`, `Acquire`,
  `Release`, `AcqRel`, `SeqCst`); anything else is
  `HAPL_ATOMIC_BAD_ORDER`. Lowering uses GCC/Clang `__atomic_*`
  builtins on plain pointers (spec §8.4a); MSVC `cl` has no
  `__atomic_*` builtins, so atomic programs are gcc/clang-only in v1
  (documented limitation). Shape/type violations are
  `HAPL_ATOMIC_BAD_OPERAND` / `HAPL_ATOMIC_BAD_TYPE`.

Thread-local storage: `thread_local pub abstraction x of T = init`
(value declarations only, else `HAPL_TLS_BAD_DECLARATION`) lowers to
C11 `_Thread_local`. There are no TLS destructors in v1: non-scalar
TLS values are not run through drop glue at thread exit, so prefer
scalar TLS state. Per-CPU data is the explicit pattern: a fixed array
indexed by `std/thread.cpu_id()` (`hapl_cpu_id`; Windows reports the actual processor number, POSIX hosted builds report a per-thread index (pthread hash % 64), freestanding embedders override the weak default where supported).

Callbacks: passing a capture-free function value to an `extern`
whose parameter is a function type passes the raw C function pointer
(plain convention, no env); capturing closures there are rejected
(`HAPL_CALLBACK_CAPTURE_UNSUPPORTED` diagnostic from the backend) —
use an env-first extern convention (as in thread spawn / trap handler)
for capturing callbacks. `ptr_cast` (unsafe, pointer-to-pointer only)
bridges representation pointers (e.g. `*mut UInt8` for `qsort`).

## 5.9 Stack reporting, compact references, data stacks

**Stack usage reporting.** `haplc query stack <file>` prints
per-function frame estimates and the worst-case call-chain depth.
The estimator counts, per function, parameter sizes plus each
`bind` statement's value size once (destructuring binds count the
whole value once), under the §8.2 layout model; lambda bodies count
into their enclosing function. The call graph uses direct named
calls only (methods and closure calls are not edges). Worst case is
the frame-weighted longest call path; recursive cycles report
`unbounded (recursive cycle: …)`. This is a documented lower-bound
estimate of named locals — temporaries, spills, and callee-saved
registers in the actual C frame are not counted, so it is not a
guarantee of C stack consumption. The `stack_budget: N` clause enforces this estimate at compile time (worst-case from the annotated function; cyclic reachability is unbounded), and `handle_budget: N` caps static handle-acquiring call sites — see §4.1a.

**Compact references.** `CompactPtr[T]` (`std/core`) is a 32-bit
offset from a registered arena base (`set_compact_base`), for
arena-resident data in 64-bit kernels. `compact_from_ptr(p)` (safe)
converts a raw pointer to an offset, trapping unless a base is set
and `base ≤ p ≤ base + 4GiB − 1`; `compact_to_ptr` /
`compact_to_mut_ptr` (unsafe) reconstruct the pointer.
`sizeof(CompactPtr[T]) == 4`. There is no validity tracking or
provenance beyond the base+range check, and no collection: the
arena's lifetime rules (§5.2) still govern the referent.

**Data stacks.** `std/datastack` is an explicit bump allocator over
a caller-supplied buffer: `init_data_stack`, `ds_alloc`
(alignment-checked, zeroed; overflow traps), `ds_mark` /
`ds_rewind` (rewinding past the current top traps), `ds_reset`,
`ds_used`. Scoped phases mark on entry and rewind on exit; storage
is never freed individually. One default data stack per process in
v1 (embedders needing several must re-init discipline — documented
limitation). Data stacks compose with §5.2 regions: regions remain
the safe-language lifetime discipline; the data stack is the
kernel-controlled substrate beneath it.
