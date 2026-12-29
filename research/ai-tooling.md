# AI tooling + human diagnostics for HAPL

Scope: evidence for a semantics-first language (abstractions, `requires`/`ensures`
contracts, pipelines, pattern matching) built for humans and autonomous agents,
with a Rust compiler emitting portable C11/C17. Claims are labelled
**Observation** (directly in a primary source) or **Inference/Recommendation**.

## 1. What good diagnostics teach

**Observation — rustc.** `rustc --error-format json` emits one JSON object per
line, each with `message`, stable `code` (`{code:"E0277", explanation:...}`),
`level`, `spans[]` (`file_name`, byte/line/column start/end, `is_primary`,
`label`, `suggested_replacement`, `suggestion_applicability`, `expansion`), and
recursive `children[]` for help/notes [1]. Suggestions carry a confidence:
`Applicability::MachineApplicable` … `MaybeIncorrect`; the guide says "Be
conservative when choosing the level" and that humans/tools may still apply
lower-confidence fixes [1]. It also warns: keep spans minimal, avoid duplicate
errors for the same fault, and make the primary span/label stand alone in an IDE
[1]. **Failure mode to not copy:** NDJSON lines are "not valid JSON" taken
together, defeating generic JSON tools [1].

**Observation — Gleam.** Errors are *context-aware*: types are rendered in the
syntax/alias the programmer used in that module (`order.Order` vs
`some_imported_module.Order` vs unqualified `Order`) [3]. Messages name
expected vs found ("The + operator expects Int … But this argument has type:
order.Order") and give an actionable hint (pattern-match a `Result`) [3].
Exhaustiveness errors show the missing pattern in user syntax and offer a code
action to insert it [4].

**Observation — Roc.** Recent work lists the same pattern: "did you mean the
closest in-scope name", naming the *inner* type missing a method instead of the
outer type, showing *what makes a function effectful*, reporting a missing
module at the `import` line instead of aborting the whole check and hiding other
errors, and parse errors pointing at the offending token [9].

**Observation — LSP / gopls / tsserver.** LSP `Diagnostic` has `range`,
`severity`, `code` (int|string), `codeDescription.href`, `source`, `message`,
`tags`, `relatedInformation[]`, and opaque `data` preserved to code-action
requests; `CodeAction` kinds distinguish `quickfix` from `source.fixAll` [2].
gopls uses `source` to distinguish compiler vs `go list` vs analyzer findings,
links each diagnostic to docs, and only "indisputably safe" fixes are
`source.fixAll` [5]. tsserver exposes numeric codes never reused, chained
`messageText` (nested expected/fresh reasons), and `relatedInformation` spans
(e.g. duplicate-declaration sites) [6][7].

**Inference:** the shared, proven core is *stable code + minimal span(s) +
expected/found + related spans + confidence-rated fix*, rendered three ways
(human text, JSON, LSP) from one internal record. Prose alone is not an API.

## 2. What is measured about LLMs — and what is not

**Observation — language frequency dominates typing.** MultiPL-E translated
HumanEval/MBPP to 18 languages (arXiv:2208.08227, DOI 10.1109/TSE.2023.3267446)
[8]. Codex pass@1 was statistically indistinguishable from Python only for
C++, JavaScript, Scala, TypeScript; it fell reliably for medium/low/niche
languages [8]. There was *no overall effect* of type annotations on pass@1
(HumanEval p=0.33, MBPP p=0.23), but replacing precise TypeScript types with
`Any` hurt (−2.5%, p<0.001), while removing Python annotations did not (p=0.23)
[8]. The authors infer informative types matter where annotations are idiomatic
— fitting the training distribution — not as a universal search constraint [8].

**Observation — feedback helps repair, repository tasks stay hard.**
Self-Debugging (arXiv:2304.05128) improved accuracy by up to +12% on
TransCoder/MBPP with unit-test feedback, +2–3% (hardest +9%) on Spider without
tests via explanations, and matched/outperformed baselines generating >10×
candidates [10]. SWE-bench (arXiv:2310.06770) found the best 2023 model
(Claude 2) resolved 1.96% of 2,294 real multi-file GitHub issues, because tasks
require coordinating changes across functions/files in large contexts [11].

**Hypotheses lacking direct evidence (do not assert):** (a) that *contracts*
(`requires/ensures`) raise first-attempt success; (b) that HAPL's regularity or
verbosity per se beats Python/Rust for agents; (c) any specific token savings
from JSON vs text diagnostics. No primary study above measures contract
languages, a new low-resource language, or diagnostic-format ablations.
Frequency in training data is the confound: a novel language starts with ~zero
pretraining exposure, so early agent success will likely track *provided
context* (examples, signatures, diagnostics), not syntax elegance [8][11].

## 3. Recommendation: minimal position for HAPL

**Ship one diagnostic record, three renderers, one query CLI (later LSP).**

```json
{"schema":1,"code":"HAPL_TYPE_MISMATCH","explanation_url":"https://…/HAPL_TYPE_MISMATCH",
 "severity":"error","message":"expected Int, found Temperature",
 "primary":{"file":"a.hapl","bytes":[42,58],"line":[3,3],"col":[5,21],"label":"here"},
 "related":[{"file":"a.hapl","bytes":[10,20],"label":"declared here"}],
 "expected":{"type":"Int"},"found":{"type":"Temperature"},
 "contract":null,
 "fixes":[{"kind":"replace","span":[42,58],"replacement":"…",
           "confidence":"machine-applicable"}],
 "children":[{"level":"help","message":"pattern-match the Result first"}]}
```

Rules: (1) string codes `HAPL_<DOMAIN>_<NAME>`, never reused, each with an
explanation URL (rustc/LSP pattern [1][2]); (2) spans as UTF-8 *bytes* plus
line/col, primary span minimal [1]; (3) typed `expected`/`found`/
`contract:{kind:"requires"|"ensures", expr, span}` — HAPL-specific, since
contract violations otherwise degrade to prose; (4) fixes are edits with
`confidence ∈ {machine-applicable, maybe-correct, unsafe}` — agents may
auto-apply *only* the first, and only after re-checking [1][5]; (5) output is
a single valid JSON document `{schema, diagnostics:[]}` (fixing rustc's NDJSON
flaw [1]), non-zero exit iff any error; human rendering can be Gleam-style
boxes reusing user aliases [3][4].

Queries (same backend, no LSP yet): `hapl check --format=json|text`,
`hapl query type <file>:<byte>`, `hapl query hover|definition|references`,
`hapl query contract <fn>` (returns requires/ensures + examples/tests).
Expose exactly these via LSP later (`publishDiagnostics`, `codeAction`,
`hover`, `definition`, `references`) [2][5]; do not invent a second protocol —
tsserver's bespoke protocol is the cautionary cost [6].

**Language-design corollary (Inference):** prefer a small, regular core that
is *inferrable from few examples*: explicit but short type/contract syntax,
one pipeline form, exhaustive matching with compiler-generated missing arms
[4]. Verbosity that merely repeats inferable types costs tokens and errors
with no measured benefit [8].

## 4. Evaluation harness (build before claiming "agent-friendly")

- **Tasks:** (a) MultiPL-E-style translated function tasks; (b) seeded-error
  repair (mutate correct programs: type, contract, exhaustiveness, name);
  (c) mini-SWE tasks: 2–5 file changes with fail-to-pass tests [11].
- **Ablations (the only way to answer §2's open questions):** JSON vs text
  diagnostics; with/without `expected/found`+contract fields; with/without
  machine-applicable fixes; precise vs `any`-like annotations [8].
- **Metrics:** pass@1, repairs-to-green, turns/tokens/$ to green, % auto-applied
  fixes that break tests, human time-to-fix on sampled errors.
- **Controls:** fixed model+temperature, same context budget, report per-task
  variance; publish negative results. Re-run per model generation — 2023
  SWE-bench numbers (1.96%) are already historical [11].

## 5. Failure modes, costs, what NOT to copy

- **Suggestion overconfidence:** wrong `machine-applicable` fixes silently
  corrupt code — be conservative, re-check after apply [1][5].
- **Error cascades:** aborting early (Roc's old module-not-found) hides real
  errors; cap but continue checking independent declarations [9].
- **Diagnostic bloat:** tokens are the agent's budget; `children`/related spans
  must be capped and on-demand (`--max-diagnostics`, explain-on-request).
- **Code churn:** renumbering/reusing codes breaks agents' learned mappings —
  codes are forever [6][1].
- **Do not copy:** rustc NDJSON-as-JSON [1]; tsserver's bespoke protocol and
  numeric-only codes [6][7]; Gleam's full context-awareness before the core
  checker exists (nice, but requires alias-aware printing everywhere) [3].
- **Contract risk (inference):** an `ensures` failure with poor spans will be
  *less* debuggable than a type error; contract diagnostics need the same
  expected/found/span discipline from day one, or agents cannot repair them.

## Coverage status

Checked directly: rustc dev guide, LSP 3.17 spec, Gleam posts, Roc CHANGELOG,
gopls docs, tsserver protocol/wiki, MultiPL-E, Self-Debugging, SWE-bench.
Uncertain: any claim that contracts or HAPL regularity improve agent success —
no evidence found; treated above as hypothesis to test with §4.

## Sources

1. Rust Compiler Development Guide, Errors and lints — https://rustc-dev-guide.rust-lang.org/diagnostics.html
2. LSP 3.17 Specification — https://microsoft.github.io/language-server-protocol/specifications/lsp/3.17/specification/
3. Gleam, Context-aware compilation — https://gleam.run/news/context-aware-compilation
4. Gleam, Convenient code actions — https://gleam.run/news/convenient-code-actions
5. Gopls: Diagnostics — https://go.dev/gopls/features/diagnostics
6. TypeScript wiki, Standalone Server (tsserver) — https://github.com/microsoft/TypeScript/wiki/Standalone-Server-%28tsserver%29
7. TypeScript `src/server/protocol.ts` — https://github.com/microsoft/TypeScript/blob/main/src/server/protocol.ts
8. Cassano et al., MultiPL-E (arXiv:2208.08227, DOI 10.1109/TSE.2023.3267446) — https://arxiv.org/abs/2208.08227
9. Roc CHANGELOG (Better Error Messages) — https://github.com/roc-lang/roc/blob/main/CHANGELOG.md
10. Chen et al., Teaching LLMs to Self-Debug (arXiv:2304.05128) — https://arxiv.org/abs/2304.05128
11. Jimenez et al., SWE-bench (arXiv:2310.06770) — https://arxiv.org/abs/2310.06770
