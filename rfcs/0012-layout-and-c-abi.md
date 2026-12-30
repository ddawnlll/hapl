# ADR-0012: Exact layout intrinsics, static assertions, and stable C ABI

Status: implemented.

## Context

Kernel/FFI code cannot trust struct layout implicitly: field order,
padding, and alignment must be exact, checkable, and identical in the
HAPL checker and the C compiler. Separately, generated C previously
gave every function external linkage with no documented stable ABI,
so C consumers had no contract for which symbols are API.

## Decision

- **Layout intrinsics over values:** `sizeof(v)`, `alignof(v)`,
  `offsetof(v, v.field)` (value-based, `UIntSize` result) computed by
  a shared layout model in `ty.rs` (LP64: scalars by width,
  `String`/`Vec` 24, slices/closures 16, pointers 8, enums as
  tag+union mirroring emission, opaque unwraps to representation,
  generics substituted). Type-parameterized types are rejected
  (`HAPL_LAYOUT_UNKNOWN_TYPE`).
- **Static assertions, twice-checked:** the checker constant-evaluates
  `static_assert` conditions (false → `HAPL_STATIC_ASSERT_FAILED`),
  and MLIR/cgen additionally emit the assertion into C as
  `_Static_assert(<expr with real sizeof/_Alignof/offsetof>, msg)` in
  the owning module file, so the C compiler independently verifies
  layout against the target ABI. Checked arithmetic inside assertions
  is folded to raw C operators (constant expressions only).
- **`repr(C)`** keeps its §6.4 meaning (declaration order, C layout);
  without it, the layout model describes the shipped compiler's
  choice only.
- **Linkage = visibility:** `pub` non-generic functions and externs
  are external-linkage with stable `hapl__<name>` symbols declared in
  the emitted common header (the v1 stable C ABI). Everything else
  (private, generic instantiations, methods, lambdas, adapters,
  helpers) is `static`/internal. Private functions called only within
  their module stay static; HAPL privacy already forbids cross-module
  calls to them, so internal linkage cannot break valid programs.

## Consequences

- Layout model is LP64-specific; 32-bit targets would need a model
  parameter (documented limitation, not hidden).
- `offsetof` takes a member expression as its second argument purely
  as a field designator; the value is not evaluated.
- Renaming a `pub` function or changing its signature is an ABI break
  for C consumers and must be treated as a major-version change.
