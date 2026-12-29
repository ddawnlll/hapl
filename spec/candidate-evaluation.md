# Candidate-Syntax Evaluation (Syntax A vs Syntax B)

Evidence base: the four corpus programs written in both syntaxes (`corpus/a*.hapl`,
`corpus/b*.hapl`): semantic domain, contracts+generics, resources/memory, CLI app.
Corpus authorship is by the same hand for both — a known bias; scores below are
judgement, and agent-generation claims are **hypotheses** until the ADR-0006
evaluation harness exists.

## Measured size (`wc` on the corpus files, 2026-12-29)

| Program | A words | A lines | B words | B lines |
|---|---|---|---|---|
| 1 semantic domain | 255 | 57 | 155 | 34 |
| 2 contracts/generics | 172 | 41 | 130 | 37 |
| 3 resources/memory | 191 | 50 | 122 | 39 |
| 4 CLI app | 100 | 33 | 75 | 25 |
| **Total** | **718** | **181** | **482** | **135** |

Caveats: Syntax B corpus silently assumes a Rust-like prelude (no `from … use`
imports, `args()`/`println!` magic, `clone()`), so part of B's lead is omitted
explicitness rather than syntax economy. Syntax A corpus writes all types
explicitly; A permits inference-omitted annotations (§3.3), which would narrow
the gap. B1's `impl Add/Sub/Mul` stubs also hide implementation bodies that A's
bare operator-table entries generate from the checked-op rules.

## Scoring (1 poor – 5 excellent)

| Criterion | A "Abstraction form" | B "Modern/Rust-like form" | Notes |
|---|---|---|---|
| Distinctive HAPL identity (§7 goal) | 5 | 2 | A keeps abstraction/of/which/with/bind/lambda — the recovered founding vocabulary. B is recognisable Rust/Go. |
| Consistency (one form per concept) | 5 | 3 | A: every callable/type/value is an `abstraction … of …`. B needs type/struct/enum/trait/impl/fn — 7 declaration heads. |
| Token economy (measured) | 3 | 4 | B smaller on paper (482 vs 718 words), partly by hiding imports/prelude. A's `of lambda(` costs ~2 tokens/function. |
| Parse/format ease | 4 | 5 | Both brace-based (the real win vs legacy indentation+Menhir). B's forms are the most-trodden path; A's uniform decl is simpler to parse uniformly but `which`-construction and contextual keywords need care. |
| Semantic explicitness | 5 | 3 | A's operator table states permitted ops in one place; B scatters `impl` blocks. A's `make`/`.raw` privacy is visible; B hides it in `impl` conventions. |
| Memory-model surface | 4 | 3 | A corpus: `region {}`, `inout x`, `with {}` read as language, not library. B corpus: `&mut`, `*counter += 1`, `..acct`, `clone()` noise — familiar but leaks the pointer model A exists to avoid. |
| Agent predictability | 3 (hypothesis) | 4 (hypothesis) | B resembles high-resource training languages; A is more regular/uniform (fewer forms to mix up) but novel. **Unmeasured** — ADR-0006 harness must test A-vs-B generation/repair before this criterion is weighted in public claims. |
| Migration from legacy intent | 5 | 2 | A is a disciplined evolution of legacy examples (same keywords, same concepts); B is a fresh start that discards the docs corpus. |

## Decision

**Adopt Syntax A**, with three mitigations for its measured verbosity:

1. Optional type annotations under §3.3 inference (public signatures annotated by lint).
2. Sugar: `abstraction f of (params) -> T { … }` accepted on input, canonicalised by
   the formatter to the `lambda` form (§2.2) — writers save tokens, output stays uniform.
3. Explicit imports stay (B's implicit prelude is exactly the hidden-assumption style
   HAPL rejects); a small `std/core` auto-import list may be revisited by RFC with data.

Rejected: B as primary syntax (identity + explicitness loss outweigh token savings);
any revival of legacy multi-form declarations or the ten-operator pipe family.

## Open syntax questions carried into implementation (task 3/4)

- `conforms` clause syntax for interface satisfaction (§3.2) — corpus A used bounds
  only; pick when implementing generic min/sort in the stdlib test corpus.
- Re-export syntax (`pub from … use`) in §6.1.
- String interpolation `{expr}` interaction with struct-literal braces in parser.
- Whether `region` blocks need a named form for loops (`region r { … }` with explicit
  allocator handle) once task 5 finds a case the anonymous form cannot express.
