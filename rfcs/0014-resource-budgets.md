# ADR-0014: Resource budgets — stack and handle budgets as clauses

Status: implemented.

## Context

`alloc_budget` caps allocation sites, but kernel code also needs
bounds on stack depth and live handles. Stack usage was report-only
(`haplc query stack`), and handles (threads/sockets) were unbounded
statically.

## Decision

- `stack_budget: N` compares N against the frame-weighted
  worst-case stack depth *from the annotated function* (the §5.9
  estimator: params + bind sizes, direct-call graph). Recursive
  cycles make the worst case unbounded and fail any finite budget.
- `handle_budget: N` counts static handle-acquiring call sites in
  the body (`spawn_int`, `listen`/`accept` callees, by name) — a
  site budget like `alloc_budget`, documented as such; transient
  open/use/close APIs (fs read/write) are not counted.
- Malformed forms (duplicates, non-literal/negative) are
  `HAPL_RESOURCE_BAD_CLAUSE`; exceedances are
  `HAPL_STACK_BUDGET_EXCEEDED` / `HAPL_HANDLE_BUDGET_EXCEEDED` at the
  declaration name. Stack and handle budgets may combine with the
  allocation clauses.

## Consequences

- Stack budgets inherit the estimator's documented limits
  (temporaries/spills excluded): they bound the *model*, and C-side
  measurement remains the embedder's duty for hard guarantees.
- Handle counting is by callee name (conservative, static); aliased
  or method-disguised acquisitions can evade it — documented, not
  hidden.
- `--nostdlib` linking on Mach-O additionally passes `-static`
  (ld64 requires it for static executables); on ELF targets the
  embedder supplies `_start`, as documented in §8.4a.
