# Research Synthesis — Decisions Proposed for HAPL vNext

Synthesis of `research/semantic-types.md`, `research/contracts-verification.md`,
`research/memory-model.md`, `research/c-backend.md`, `research/ai-tooling.md`,
against `research/audit-current-state.md`. Each decision below is recorded as a
proposed ADR in `rfcs/`; none is final until task `language-identity-spec` ratifies it
with candidate-syntax programs.

## 1. Language identity (proposed)

HAPL is a **semantics-first native language**: every declared type is a nominal
abstraction with a meaning, construction rules, an explicit operation table, and
contracts. Distinctive bet, versus Rust/Zig/Odin/Go:

- Memory safety without a borrow checker, GC, or discipline-only allocators:
  *value ownership + lexical regions + one-call mutable projections* (`research/memory-model.md`).
- Correctness tiers that are honest by construction: contracts are
  proven/disproven/unknown/malformed, never silently assumed (`research/contracts-verification.md`).
- The compiler is a **queryable semantic database** for AI agents, not a text-error printer:
  one diagnostic record, three renderers, JSON-first (`research/ai-tooling.md`).

## 2. Decision summary

| Area | Adopt | Reject (for v1) | ADR |
|---|---|---|---|
| Semantic types | Opaque nominal wrappers; validated `make` construction (only defining module); closed operator table (nothing inherited); explicit named conversions; suffixed literals via `make`; zero-cost transparent layout, nominal names kept in generated C headers | F# measure inference/erasure; Ada subtypes & inherited ops; automatic unit scaling; generic dimension algebra; proofs in default signatures | 0002 |
| Contracts | Tier 0 malformed/purity/frame checks; Tier 1 const-fold + interval/range + CFG (signedness-aware machine intervals); Tier 2 runtime trap checks for UNKNOWN (default `check-unknown`); strict `error-unknown` mode; SMT export opt-in later, step-budgeted, pinned | Eiffel runtime-only; mandatory SMT default; dependent-proof surface (Lean/Idris-style) as default | 0003 |
| Memory | Values own contents; move-if-dead else copy; lexical regions/arenas are the only safe-heap lifetime; `inout` projections (non-storing, non-escaping, disjointness checked syntactically); capture-by-value closures; explicit allocator handle in ABI; alloc failure = `Result`; `unsafe` block exits the model | Rust borrow checker; Zig discipline-only; Vale generational fat refs; Austral-style global linearity; Koka refcount runtime; GC | 0004 |
| C backend | C17 ISO mode, one `.c/.h` per module + small `hapl_runtime`; checked-arithmetic helpers (portable, unsigned-based), bare signed ops only with a proof comment; statement temps (defined eval order); no `restrict`/type-punning/bit-fields; tagged structs, fat closures/slices; monomorphised generics, `hapl__` mangling; `#line` + comments; freestanding-first | `-fwrapv` reliance; GNU extensions by default; QBE/second backend; single-file amalgamation; `setjmp` for failure; `__builtin_*_overflow` | 0005 |
| Diagnostics/agents | Single diagnostic record `{code, spans(bytes+line/col), expected/found, contract, fixes[confidence], children}`; single valid JSON document (schema:1), codes never reused; text/Gleam-style rendering from same record; query CLI first (`check/query type|hover|definition|references|contract`), LSP maps onto same backend; agent-eval harness built *before* any "agent-friendly" claim | rustc NDJSON-as-JSON; bespoke tsserver-style protocol; numeric-only codes; unconfident auto-fixes | 0006 |
| Syntax/declarations | One declaration form replacing abstraction/bind/function/lambda proliferation; keep `which` (exhaustive construction) vs `with` (partial update) *concepts* re-homed in the single form; one primary pipe `\|>` (+ at most one semantic variant, to be tested); braces/indent discipline decided by candidate corpus in task 2 | Ten pipe spellings, reversed assignments (`=+`), Zig-grammar, token-rewriting preprocessor, macro defines | 0001 |
| Toolchain/layout | Rust workspace under `compiler/` (subtree sync preserved); legacy OCaml → `compiler/legacy/ocaml/` via `git mv` when Rust passes spec corpus; real build/test CI added with first skeleton | Big-bang delete of legacy; new top-level component breaking subtree prefixes | 0007 |

## 3. Cross-cutting risks the spec must answer (task 2)

1. `inout` disjointness + move-if-dead are the two load-bearing analyses of the memory
   model; both must be *local* and testable, or the safety story collapses.
2. Region leaks in loops: needs inner `region` blocks + a lint; accepted consciously.
3. Interval analysis over machine integers must be wrap-aware or PROVEN labels will lie
   (contracts note) — test against emitted C semantics, UBSan as oracle in CI only.
4. Currency/dimension confusion is prevented only when the programmer declares distinct
   types; the compiler cannot invent semantics (semantic-types note). Docs must say so.
5. No measured evidence yet that contracts/regularity improve agent outcomes
   (ai-tooling note §2/§4): build the harness, publish whatever it shows, including negatives.

## 4. Evidence quality

All five notes cite primary sources (specs, official docs, papers with DOIs/arXiv ids)
with coverage-status sections declaring shallow spots (e.g. Idris2 landing docs only in
contracts note; no empirical agent-ergonomics data found anywhere). URL-level verification
of every citation is scheduled in task `testing-quality-docs-repo`; quantitative claims
in these notes are traceable to their Sources sections line-by-line.
