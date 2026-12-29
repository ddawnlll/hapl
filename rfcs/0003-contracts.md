# ADR-0003: Tiered contracts — proven / disproven / unknown / malformed

Status: implemented for Tier 0–1 + Tier-2 runtime checks (2026-12-29); Tier 3 SMT is experimental opt-in (`--verify-smt`, solver-external, UNKNOWN preserved without z3). Conformance: tests/typecheck.rs contract suite + tests/toolchain.rs smt test.

## Decision (proposed)

Contract clauses (`requires`/`ensures`/invariants) are pure, total boolean expressions
over parameters, `old` (ensures only), and `result` (ensures only). Every clause at
every site is classified exactly one of **proven / disproven / unknown / malformed**;
unknown is never displayed as success (goal contract).

- **Tier 0 (always):** malformed detection — impurity, misplaced `old`, non-boolean,
  frame violations. Always an error.
- **Tier 1 (default):** constant folding + signedness-aware interval/range analysis +
  control-flow propagation, solver-free. Proven ⇒ no code emitted. Disproven ⇒ error
  with counterexample value. Applies at call sites (preconditions), every return path
  (postconditions), and loop heads (invariants).
- **Tier 2 (UNKNOWN fallback, default policy `check-unknown`):** emit C trap checks
  tagged with clause id/span/values, Eiffel-style. Per-crate policies:
  `check-unknown` (default) | `assume-unknown` (explicit, FFI-facing opt-in) |
  `error-unknown` (strict mode).
- **Tier 3 (future opt-in):** discharge obligations to a pinned SMT solver behind a
  flag, step-budgeted (never wall-clock), preserving UNKNOWN on timeout.

`old` snapshots only mentioned variables; aggregates deep-copy-or-forbid above Tier 2.
Postcondition execution must not change observable behaviour (pure predicates; snapshot
before body runs).

## Rejected

Runtime-only contracts (Eiffel — late, and checks-off builds become comments);
mandatory SMT by default (nondeterministic timeouts, compile-time burden, false
cross-target confidence); assume-only (unsound at public/FFI APIs); dependent-proof
encoding as the everyday surface (Lean/Idris — sound but proof-term tax on every signature).

## Consequences / risks

Relational/heap contracts will often be UNKNOWN — Tier 2 covers them at runtime cost.
Interval soundness over wrapping machine arithmetic is the main correctness risk:
intervals must be machine-aware and tested against emitted C (UBSan oracle in CI).
