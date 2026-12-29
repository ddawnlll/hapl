# 4. Contracts & Verification

Status: implemented for Tier 0–1 + Tier-2 runtime checks (2026-12-29); Tier 3 SMT is experimental opt-in (`--verify-smt`). Conformance: compiler/tests/typecheck.rs.

## 4.1 Syntax & scope

Contract clauses appear on functions (`requires`/`ensures`) and types
(`requires`/`ensures`/`invariant`).

```hapl
pub abstraction divide of lambda(a: Int64, b: Int64) -> Int64
    requires b != 0
    ensures (result * b) + (a % b) == a
{
    a / b
}
```

- A clause is a **pure, total** boolean expression: no calls except to functions
  declared `pure` (core math/comparison ops and user `pure` lambdas), no mutation,
  no division that can trap (Tier-0 malformed if a trapping op is unprovably safe).
- In `requires`: parameters (and, on types, `self`/the raw value in `make`).
  In `ensures`: parameters, `result`, and `old.<name>` for parameters read at entry.
  `old`/`result` anywhere else is malformed. On types, `ensures` binds `self`
  (the value being constructed/validated).
- An optional message: `requires b != 0 else "denominator"` — string literal only.

## 4.2 The four states (normative)

Every clause × site is classified **proven**, **disproven**, **unknown**, or
**malformed**. Diagnostics state the abstract fact used ("interval of b is 1..9").
Unknown is never rendered as success, coverage, or a passing check.

| State | Meaning | Behaviour |
|---|---|---|
| proven | Tier-1 analysis proves the clause | no code emitted; may enable bare C ops (08) |
| disproven | analysis finds a counterexample (e.g. constant `b := 0`) | compile error with the counterexample; waivable only as `unsafe`-adjacent explicit override (future) |
| unknown | analysis cannot decide | per-crate policy: `check-unknown` (default: runtime trap check) \| `assume-unknown` (explicit, FFI-facing) \| `error-unknown` (strict) |
| malformed | impure/non-bool/misplaced `old`/trapping op | always a compile error |

## 4.3 Tier 1 analysis (default, solver-free)

Constant folding (including `comptime`), interval/range abstract interpretation over
machine integers (wrap-aware: intervals over mathematical integers intersected with
the type's range; unsigned and signed handled distinctly), and control-flow
propagation of facts (assignments, refinements from `if`/`match` guards, loop-head
invariants from type invariants + `invariant` clauses). Applied to: `requires` at
each call site, `ensures` at each return path, type invariants at construction/`make`
and after each operator.

## 4.4 Tier 2 runtime checks & failure semantics

UNKNOWN clauses in `check-unknown` mode emit a trap check calling
`hapl_fail(clause_site_id)` (hosted: abort with diagnostic; freestanding: embedder
hook). `requires` checks occur before the call body on every path; `ensures` checks
occur on **every** return path, evaluating `result`/`old` snapshots taken at entry.
Contract evaluation must not change observable behaviour: purity (Tier 0) plus
snapshot-on-entry for `old` (copies for scalars; aggregates: deep-copy above Tier 1,
shallow + runtime check at Tier 2 — specified per clause kind in conformance tests).

## 4.5 Tier 3 (experimental, opt-in — implemented)

Obligations are exported to an external QF_LIA solver behind `--verify-smt`
(`$Z3` or `z3` on PATH, 5s timeout). Timeout or missing solver ⇒ UNKNOWN,
preserved — never reported as proven. Tier 3 is never part of default
`hapl build`. Rationale and rejected mandatory-SMT costs: ADR-0003.

## 4.6 What contracts do NOT guarantee

Contracts state properties of values and pure computations. They do not prove
termination, absence of data races, protocol compliance across calls, or anything
about `unsafe`/FFI code. A `pure` annotation is itself checked only for Tier-0
purity syntactic rules in v1 (no effect system) — stated honestly, not oversold.
