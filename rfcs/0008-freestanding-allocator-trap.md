# ADR-0008: Freestanding foundation — allocator interface, trap handler, nostdlib linking

Status: implemented (C ABI + trap handler HAPL wrapper + driver flag);
HAPL-level custom-allocator installer deferred to raw pointers.

## Context

Kernel development needs three foundations before anything else:
(1) a runtime that truly does not depend on libc when freestanding,
(2) a replaceable allocator so kernels can supply their own memory
discipline, and (3) a configurable trap/panic path instead of a fixed
abort. The prior runtime had a freestanding arena and a fixed
`hapl_fail`, but allocations bypassed any single choke point (malloc in
string buffers, realloc in vec growth, direct free calls), and there
was no way to install a handler.

## Decision

- **Allocator interface (C ABI).** `hapl_set_allocator(alloc, free, ctx)`
  / `hapl_reset_allocator()` install a custom allocator. All
  value-storage allocations route through it: `hapl_alloc`, string
  buffers (`hapl_str_buf`), vec growth (alloc+copy+free when custom;
  realloc otherwise), argv buffers, and thread boxes. NULL returns trap
  via `hapl_fail`. The slab/arena substrate *is* the default allocator
  and is not routed through itself. `hapl_alloc_total_bytes` accounting
  is preserved.
- **Trap handler.** `hapl_set_trap_handler(fn, ctx)`; `hapl_fail`
  invokes it with a borrowed `hapl_String` view (built without
  allocation) before the default action (hosted abort, freestanding
  halt). A returning handler does not suppress the default action.
  From HAPL: `std/trap.set_trap_handler` (signature-adapted in MLIR
  like thread spawn). The handler signature uses `hapl_String` (not
  `const char*`) so the HAPL closure type `(String) -> Void` matches
  the C function pointer exactly.
- **Freestanding audit.** The freestanding runtime object may reference
  only compiler-emitted memcpy/memmove/memset/strlen-class symbols;
  test-enforced (`freestanding_runtime_object_has_no_hosted_symbols`).
- **`--nostdlib`linking.** Driver flag: gcc/clang `-nostdlib` (skips
  `-lm`/`-pthread`), MSVC `/NODEFAULTLIB`. Kernel embedders supply the
  entry point; `--emit-c` output is the normal substrate.

## Consequences / deferred

- HAPL-level custom-allocator installation needs raw function pointers
  and lands with the unsafe low-level task; until then allocators are
  installed from C (`std/alloc` values remain arena handles).
- Allocation-failure behaviour is trap-only (spec §5.5): the allocator
  interface does not introduce recoverable `AllocError` returns.
- Kernel embedders linking with `--nostdlib` own their entry, stack,
  and trap/allocator setup; the runtime provides the hooks above.
