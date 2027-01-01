# Kernel Development

HAPL targets freestanding/kernel code directly: the same Goose
compiler that builds hosted programs emits C17 that links with no
libc and no hosted runtime. This page is the practical tour; the
normative text is spec §5 (memory model) and §8 (backend).

## Freestanding builds

```
haplc build --freestanding prog.hapl        # arena runtime, no libc I/O calls
haplc build --freestanding --nostdlib prog.hapl   # also: no default C runtime
```

The freestanding runtime object references only compiler-emitted
`memcpy`/`memset`/`strlen`-class symbols (test-enforced). With
`--nostdlib` you supply the entry point; `--emit-c` plus your own
link step is the usual kernel workflow.

## Allocator and trap handlers

- Custom allocators install from C via `hapl_set_allocator`
  (spec §5.5); returning NULL traps. `std/alloc` exposes the
  default arena accounting.
- `std/trap.set_trap_handler` installs a HAPL trap handler that
  runs before the default trap action (hosted abort / freestanding
  halt). It receives the trap message as a borrowed `String`.

## Allocation-free code

```hapl
pub abstraction checksum of lambda(xs: [Int64]) -> Int64
    allocation_free
{
    xs[0] + xs[1]
}
```

`allocation_free` is verified by a whole-program fixpoint
(anything unprovable counts as allocating). `alloc_budget: N`
caps static allocation sites instead. See spec §4.1a.

## Unsafe surface

Inside `unsafe { ... }` only: `&mut x` / `&x` address-of, `*p`
deref reads, `write_ptr`/`read_ptr`, pointer arithmetic,
`volatile_read`/`volatile_write` for MMIO, and `asm("...", ops...)`
(GNU syntax; gcc/clang targets). Outside `unsafe` these are compile
errors. `haplc query unsafe <file>` lists every unsafe block.

## Atomics, TLS, per-CPU

`atomic_load` / `atomic_store` / `atomic_add` /
`atomic_compare_exchange` / `atomic_thread_fence` take a
`MemoryOrder` (`std/core`) and lower to `__atomic_*` builtins
(gcc/clang; MSVC documented limitation). `thread_local` value
declarations lower to C11 `_Thread_local`.
`std/thread.cpu_id()` indexes per-CPU arrays (hosted builds report
0; freestanding embedders override `hapl_cpu_id`).

## Layout and C ABI

`sizeof(v)`, `alignof(v)`, `offsetof(v, v.field)` expose the exact
layout; `static_assert` conditions are checked by the compiler and
emitted as C `_Static_assert`s. `pub` functions are the stable C
ABI (`hapl__<name>` symbols in the emitted header); private
functions are `static` (spec §6.4, §8.2).

## Stack, compact references, data stacks

- `haplc query stack <file>` prints per-function frame estimates
  (params + bind sizes) and worst-case call-chain depth, or reports
  recursive cycles as unbounded. Estimates exclude temporaries —
  see spec §5.9 for the exact estimator definition.
- `CompactPtr[T]` (`std/core`) is a 32-bit arena offset;
  `compact_from_ptr` / `compact_to_ptr` convert with base/range
  traps. `sizeof(CompactPtr[T]) == 4`.
- `std/datastack` is a bump allocator over a caller buffer with
  `ds_mark`/`ds_rewind` scoping; overflow traps.

See also: [Data transformations](./data/transformations.md),
[Heap (allocation and regions)](./examples/heap.md).
