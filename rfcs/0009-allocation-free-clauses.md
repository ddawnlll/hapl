# ADR-0009: Allocation clauses — verified allocation-free functions and static budgets

Status: implemented.

## Context

Kernel code needs functions that provably do not allocate (interrupt
paths, early boot, lock-held sections). The memory model already
classifies allocation sites precisely (§5), but nothing let a
programmer *designate* a function as allocation-free or cap its
allocation sites, and nothing rejected a violation at compile time.

## Decision

- Syntax: two function-only contract clauses, `allocation_free`
  (marker) and `alloc_budget: N` (non-negative integer literal),
  mutually exclusive and non-duplicable (`HAPL_ALLOC_BAD_CLAUSE`).
- Semantics: whole-program conservative fixpoint over the call graph.
  A function is allocation-free iff its body contains no allocating
  sites and every callee is allocation-free. Allocating sites:
  interpolation, `vec![...]`, closure creation (body also walked),
  string/vec-typed binary operations, method/unknown/extern calls,
  calls to non-free functions (1 site per call), and
  `print`/`println` of non-`String` arguments. Permitted:
  literals (string literals are static), numeric conversion
  intrinsics, indexing/slicing/member reads, `print` of a `String`.
- `alloc_budget: N` compares the static site count (same rules,
  free-callee calls contribute 0) against N; it is a site budget, not
  a dynamic allocation count, and is documented as such.
- Enforcement: errors, not warnings — `HAPL_ALLOC_IN_ALLOCATION_FREE`
  per site, `HAPL_ALLOC_BUDGET_EXCEEDED` once per function. Runs in
  the pipeline after contract analysis, before HLIR lowering, over
  the merged program (standard library included in the fixpoint).

## Consequences

- Functions passing stringification to `println` (e.g. printing an
  `Int64`) are not allocation-free; print a `String` or pre-format.
- Lambda bodies are walked when the lambda is created (conservative):
  a stored closure's later calls are not re-verified at call sites
  beyond the creation-site count.
- Deterministic cleanup (§5.2 drop glue) composes: an
  allocation-free function handles only borrowed/static/storage-free
  values on verified paths, so early-return/match-exit paths need no
  freeing for values the function itself created.
