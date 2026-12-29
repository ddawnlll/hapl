# Heap (allocation and regions)

Allocation in HAPL is explicit in the memory model (spec §5):

- Owned `String`/`Vec` buffers are heap-allocated (hosted malloc or
  the freestanding arena); scope-exit drop glue frees fresh-owned
  locals that were never transferred into an aliasing position.
- `region { ... }` blocks group allocations for bulk teardown;
  function-lived regions accumulate until return if a loop allocates
  into them (lint `HAPL_REGION_LOOP_GROWTH` warns).
- `std/alloc` exposes allocation accounting helpers on the hosted
  runtime.

See `examples/resources.hapl` for file/thread resource patterns and
spec §5 for the full ownership/region rules.
