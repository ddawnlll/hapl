# Contracts and Static Verification: What HAPL Should (and Should Not) Promise

*For a Rust compiler emitting C11/C17, no SMT solver: which checks are feasible, and what tiered policy is honest for humans and AI agents?*

## 1. Observations: incumbent models

| System | Model | Precondition at call | Postcondition, `Result`/`old` | Contract purity | Strict mode |
|---|---|---|---|---|---|
| **Eiffel** | Runtime assertions, selectable levels [1][2] | Runtime check if enabled; violation = caller contract exception [1] | `ensure` checked on exit path taken; `Result`; `old e`=entry value [2] | Queries in contracts should be side-effect-free (discipline, not proof) | Per-class assertion levels: none/pre/…/all [1] |
| **SPARK/Ada** | GNATprove flow+proof [3][4] | Assumed in callee, proved at callers [3][4] | `Post` with `F'Result`; proved for body, assumed by callers [3] | Constrained pure/ghost functions; `Global`/`Depends` flow [4] | `check`/`check_all`/`prove`, proof levels [4] |
| **Dafny** | Boogie→Z3 SMT [5][6] | “Checks preconditions at all call sites; callee may assume” [6] | `ensures`, named returns, `old(e)`; `modifies`/`reads` frames [6] | Pure logical functions with `reads` frames [6] | Unproved = error by default [5][6] |
| **F\*** | Refinements+effects, Z3, fuel [7][8] | Refinement obligations discharged at use sites [8] | `requires`/`ensures` as effect refinements, all paths [7][8] | `Prop`/pure vs `Tot`/`ST` effects in types [8] | Timeout/warn options; fuel limits unfolding [7] |
| **Lean4/Idris2** | Dependent types, kernel-checked proofs [9][10] | No separate pre: ill-typed without proof/value | Return type encodes postcondition; `old` encoded manually | Proof irrelevance; totality/termination checked [9][10] | Interactive; `sorry` is explicit hole [9] |

SPARK/Dafny/F\* share the assume/prove split [3][5][8]. Eiffel enforces it dynamically [1][2]; Lean/Idris dissolve it into typing [9][10].

## 2. Feasible WITHOUT SMT: folding + intervals + CFG

*Inference from abstract interpretation [11][12] and SPARK's flow/proof separation [4].*

Feasible deterministically: (1) well-formedness — types, `Result` only in `ensures`, `old` only in `ensures`, purity/totality of contract expressions; (2) **constant** contracts (`b:=0` vs `requires b≠0`) by folding; (3) **interval/range** contracts — range types, overflow/div-zero/index checks when index interval ⊆ bounds, precondition proved if caller interval ⊆ required, disproved if disjoint [11][12]; (4) nullness/discriminant refinement along branches; (5) postconditions at each `return` for the same fragments, using intervals of locals/`Result` plus `old` snapshots; (6) conservative syntactic read/write frames from the call graph [4].

Not feasible without SMT/prover: relational/non-linear facts (`ensures r=old(x)*y` after loops), quantified heap properties, general termination, alias-sensitive heap postconditions. Intervals are non-relational: `x==y` tracked as intervals loses equality [12].

## 3. Cost of solver-based verification

*Observation:* GNATprove exposes per-check `--timeout/--memlimit/--steps`, multiple provers (cvc5/Z3/Alt-Ergo), levels, and classifies failures `[CODE][ASSERT][SPEC][MODEL][TIMEOUT][PROVER]` [4][13]. F\* requires fuel and quantifier-instantiation profiling [7]. Dafny guides note the prover “may be unable to prove” goals [5].

*Inference for HAPL:* (a) **Non-determinism** — wall-clock timeouts vary by machine; GNATprove recommends `--steps` “when predictable results are required” [13]. Flaky CI kills agent loops. (b) **Compile time** — dozens–hundreds of obligations per function [8]; solver cost scales with annotation cleverness. (c) **False confidence** — proofs are relative to the model (`[MODEL]` [13], Boogie encoding [6]) and assumed callees; “proved” ≠ correct emitted C, whose ABI/overflow semantics HAPL must also model. (d) **Burden** — invariants/`decreases`/frames [6] make agents optimise for the solver.

## 4. Diagnostics: four states, never conflated

- **PROVEN** — “`divide(a,b)` requires `b≠0`: proven — interval of `b` is `1..9`.” Cite the abstract fact.
- **DISPROVEN** — “false — constant `b:=0` at site; counterexample `b=0`.” Error unless explicitly waived with reason.
- **UNKNOWN** — “not decided: `b` is unbounded (⊤) here; runtime check emitted/assumed per §5. Fix: narrow range type or `assert b≠0`.” Never shown as success. Mirrors GNATprove's code-vs-prover-limit split [13].
- **MALFORMED** — “`old` in `requires`; impure call in contract.” Always error.

## 5. Recommendation for HAPL

**Tier 0 (always):** malformed errors; pure/total contracts only; `old`∈`ensures`, `Result`∈`ensures` only; frame errors. Cf. SPARK/Dafny spec restrictions [3][6].

**Tier 1 (default, solver-free):** folding+intervals+CFG (§2) for preconditions at calls, postconditions at every return, loop-head invariants. PROVEN→no code; DISPROVEN→error; UNKNOWN→Tier 2.

**Tier 2 (fallback for UNKNOWN; always in debug):** emit C trap checks with clause tag/values, Eiffel-style [1][2]. Release policy per crate: `check-unknown` (default) | `assume-unknown` (explicit, FFI only) | `error-unknown` (strict, SPARK-`prove`-like [4]).

**Tier 3 (opt-in future):** export obligations to SMT behind a flag — step budgets not wall-clock, pinned solver, UNKNOWN preserved [4][7][13]. Never in default `hapl build`.

**`old`/`Result`:** snapshot only mentioned variables at entry. Scalars: copy. Aggregates: deep-copy-or-forbid in Tier ≥1; shallow+runtime-check in Tier 2. Without snapshot, relational postconditions are UNKNOWN.

### Rejected alternatives

- **Eiffel runtime-only** [1][2]: late detection; checks-off release = comments.
- **Mandatory SMT default** [4][5][7]: nondeterministic timeouts [13], burden, cross-C false confidence.
- **Lean/Idris dependent encoding** [9][10]: sound, but proof terms everywhere; unusable lightweight surface for C target.
- **Assume-only:** unsound at FFI/public APIs — where checks matter most.

### Costs/failure modes of this policy

UNKNOWNs on relational/heap contracts (expected; Tier 2 covers). Runtime checks cost size/branches; `old` snapshots may copy — mitigate snapshot-on-demand and Tier-1 proving. Main risk: mislabelled PROVEN if intervals mishandle C unsigned wrap — mitigate signedness-aware machine intervals [11] plus tests against emitted C.

## Coverage Status

Read directly: ECMA-367 [2]; AdaCore SPARK guide §§5.2,7.1,7.4,7.8 [3][4][13]; Dafny manual+specs [6], guide [5]; F\* SMT/refinement docs [7][8]; Lean4 docs [9]; abstract-interpretation papers [11][12]. Shallow: Idris2 (landing docs only [10]; no distinct contracts feature found — inference). Semantic Scholar rate-limited; OpenAlex/arXiv used [14][15]. No fabricated sources.

## Sources

1. Meyer, *Design by Contract* — https://se.inf.ethz.ch/~meyer/publications/old/dbc_chapter.pdf ; https://se.inf.ethz.ch/courses/2011a_spring/soft_arch/lectures/15_softarch_contracts.pdf
2. ECMA-367 Eiffel Standard (2006) — https://www.ecma-international.org/wp-content/uploads/ECMA-367_2nd_edition_june_2006.pdf ; https://www.eiffel.org/doc/eiffel/ET-_Design_by_Contract_%28tm%29%2C_Assertions_and_Exceptions ; https://se.inf.ethz.ch/~meyer/ongoing/etl/LANGUAGE.pdf
3. SPARK UG §5.2, §7.4 — https://docs.adacore.com/spark2014-docs/html/ug/en/source/subprogram_contracts.html ; https://docs.adacore.com/spark2014-docs/html/ug/en/source/how_to_write_subprogram_contracts.html
4. SPARK UG §7.1 GNATprove modes — https://docs.adacore.com/spark2014-docs/html/ug/en/source/how_to_run_gnatprove.html
5. Leino et al., *Getting Started with Dafny* — https://leino.science/papers/krml220.pdf ; arXiv:1701.04481 https://arxiv.org/html/1701.04481
6. Dafny Reference Manual/Specifications — https://dafny.org/dafny/DafnyRef/out/DafnyRef.pdf ; https://github.com/dafny-lang/dafny/blob/master/docs/DafnyRef/Specifications.md
7. F\* Tutorial, SMT/fuel — https://fstar-lang.org/tutorial/book/under_the_hood/uth_smt.html
8. F\* Tutorial, refinements/effects — https://fstar-lang.org/tutorial/book/part1/part1_getting_off_the_ground.html ; https://fstar-lang.org/tutorial/book/intro.html ; https://fstar-lang.org/tutorial/book/part4/part4_pure.html
9. Lean4 docs — https://docs.lean-lang.org/theorem_proving_in_lean4/Propositions-and-Proofs.html ; https://lean-lang.org/theorem_proving_in_lean4/Induction-and-Recursion.html
10. Idris2 docs — https://idris2.readthedocs.io/en/latest/
11. Regehr & Duongsaa, TOPLAS 2006 doi:10.1145/1134650.1134657 — https://doi.org/10.1145/1134650.1134657 ; Schachte et al., *Interval Analysis & Machine Arithmetic* — https://people.eng.unimelb.edu.au/schachte/papers/toplas15.pdf
12. Miné, *Abstract Interpretation tutorial* — https://perso.lip6.fr/Antoine.Mine/publi/article-mine-FTiPL17.pdf ; Lesbre & Lemerre, PLDI 2024 — https://binsec.github.io/assets/publications/papers/2024-pldi.pdf
13. SPARK UG §7.8 unproved checks — https://docs.adacore.com/R/docs/gnat-25.1/spark2014/html/spark2014_ug/en/source/how_to_investigate_unproved_checks.html
14. Protzenko et al., ICFP 2017 doi:10.1145/3110261 — https://dl.acm.org/ft_gateway.cfm?id=3110261&type=pdf
15. Leino, *Dafny*, arXiv:1412.4395 — https://arxiv.org/html/1412.4395v1
