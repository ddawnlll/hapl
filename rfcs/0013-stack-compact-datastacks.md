# ADR-0013: Stack reporting, compact references, data stacks (kernel P1/P2)

Status: implemented.

## Context

Kernel code needs three more things beyond atomics/TLS: a static
answer to "how much stack does this call chain need", pointer-sized
references that stay 32-bit inside a known arena on 64-bit kernels,
and a scoped bump-allocation discipline stricter and more explicit
than regions.

## Decision

- **Stack reporting** is a compiler query (`haplc query stack`),
  not a language guarantee: frame = parameter sizes + bind-statement
  value sizes under the §8.2 layout model, worst case = longest
  frame-weighted path in the direct-call graph, cycles reported as
  unbounded. Documented as a lower bound (temporaries/spills
  excluded) — honest estimate, never a promise about C frames.
- **Compact references** are offsets, not capabilities:
  `CompactPtr[T]` is `UInt32` opaque; conversion intrinsics check
  base/range at runtime and trap via `hapl_fail`. Reconstruction is
  unsafe-gated. No validity/provenance tracking beyond base+range.
- **Data stacks** are a runtime bump allocator over one
  caller-supplied buffer per process (`std/datastack` + `hapl_datastack_*`),
  with mark/rewind scoping and trap-on-overflow / trap-on-invalid-
  rewind misuse behaviour. This is deliberately separate from §5.2
  regions: regions are the safe lifetime discipline, data stacks
  are the explicit kernel substrate.

## Consequences

- Stack numbers are estimates for budgeting, not proofs about the
  generated C frame; kernels needing hard guarantees must still
  measure/constrain at the C level.
- Compact references are only as sound as the base registration:
  forgetting `set_compact_base` or moving the arena invalidates
  stored offsets (trap on conversion, not on use).
- One global data stack in v1; multiple stacks need re-init
  discipline documented in §5.9.
