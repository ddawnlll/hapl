# ADR-0011: Atomics, TLS/per-CPU storage, and callback conventions

Status: implemented.

## Context

Kernel and systems code needs atomic operations with explicit
ordering, per-thread and per-CPU storage, and callbacks in both
directions across the C boundary. The previous surface had
env-first callback adaptations only for two hand-written cases
(thread spawn, trap handler) and no atomics or TLS at all.

## Decision

- **Atomics as intrinsics over raw pointers** (`atomic_load`,
  `atomic_store`, `atomic_add`, `atomic_compare_exchange`,
  `atomic_thread_fence`), gated by `unsafe` (except the fence, which
  touches no pointer). Ordering is a `MemoryOrder` enum variant
  resolved to `__ATOMIC_*` constants. Lowering uses
  `__atomic_*_n` builtins on plain pointers: the de-facto kernel
  compiler interface on gcc/clang. MSVC has no such builtins, so
  atomic programs are gcc/clang-only in v1 (documented, like GNU
  inline asm). `atomic_add` returns the previous value
  (`__atomic_fetch_add`) and is integer-only.
- **`thread_local` declaration modifier** on value declarations only
  (`HAPL_TLS_BAD_DECLARATION` otherwise), lowering to C11
  `_Thread_local` for both the extern declaration and the definition.
  No TLS destructors in v1. Per-CPU data is the explicit pattern of a
  fixed array indexed by `std/thread.cpu_id()`; the runtime default
  `hapl_cpu_id` returns 0 and is weak-overridable on ELF/Mach-O.
- **Callbacks, two conventions made explicit:**
  (1) env-first `(env, fn)` pairs for the existing hand-adapted
  externs (thread spawn, trap handler), which support captures;
  (2) plain C function pointers for capture-free function values
  passed to externs expecting function types (e.g. `qsort`'s
  comparator), generalized in MLIR with a capture check
  (capturing closures are rejected rather than silently losing their
  environment). `ptr_cast` (unsafe, pointer-to-pointer) bridges
  representation pointers between the conventions' types.

## Consequences

- Atomic code does not compile under MSVC `cl` in v1; the driver
  surfaces this as a C compile failure referencing the missing
  builtins (documented, not hidden).
- TLS values with heap ownership are not dropped at thread exit;
  scalar TLS state is the supported pattern.
- The plain-callback convention cannot carry captures by design;
  programs needing them use env-first externs or explicit context
  pointers.
