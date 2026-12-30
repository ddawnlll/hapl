# ADR-0010: Controlled unsafe surface — raw pointers, volatile MMIO, inline assembly

Status: implemented.

## Context

Kernel code needs raw pointers, MMIO, and occasional inline assembly,
but the language's core promise is that safe code contains no UB.
Pointer types and `unsafe` blocks existed, and member-access through
pointers plus pointer arithmetic were already unsafe-gated in the
checker, but there was no way to take an address, read/write through a
pointer as a value, perform volatile accesses, or emit inline asm.

## Decision

- **Surface syntax desugars to intrinsics** (no new expression kinds):
  `&place` → `addr_of(place)`, `&mut place` → `addr_of_mut(place)`,
  `*p` → `read_ptr(p)`. Stores use `write_ptr(p, v)`. This keeps every
  existing AST walker (HLIR, memory, contracts, formatter) untouched;
  the formatter prints the intrinsic spelling.
- **Gating:** `&` is safe anywhere. `&mut`, deref reads/writes,
  pointer arithmetic, `volatile_read`/`volatile_write`, and `asm`
  require `unsafe` (`HAPL_TYPE_UNSAFE_REQUIRED`), consistent with the
  pre-existing member-deref gate. Operand-shape errors are
  `HAPL_TYPE_BAD_POINTER_OPERAND`; asm template/operand errors are
  `HAPL_ASM_TEMPLATE_NOT_LITERAL` / `HAPL_ASM_BAD_OPERAND`.
- **Volatile:** dedicated MIR/C forms emit `(*(volatile T*)p)` so
  MMIO accesses are never optimised away, reordered, or merged.
- **Inline assembly:** literal template + scalar/pointer `"r"`-input
  operands (`%0`…), implicit `"memory"` clobber, no outputs in v1.
  GNU syntax only — documented MSVC limitation.
- **Auditability:** `haplc query unsafe <file>` lists every unsafe
  block with its enclosing declaration, making the §5.7 claim real.

## Consequences

- The formatter normalizes `&x`/`*p` to `addr_of(x)`/`read_ptr(p)`
  (idempotent thereafter); semantics are identical.
- Pointer arithmetic returns element-typed pointers in the checker
  (previously `Error` even inside `unsafe`) and lowers to plain C
  pointer arithmetic.
- Deferred: asm output operands/constraints beyond `"r"`, reference
  provenance tracking, and MSVC inline-asm syntax.
