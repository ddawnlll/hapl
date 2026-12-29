# ADR-0006: One diagnostic record, JSON-first; query CLI before LSP

Status: implemented (2026-12-29) — diagnostic record + JSON in compiler/src/diagnostic.rs; query/explain/fix/context in driver; LSP in compiler/src/lsp.rs. Conformance: tests/toolchain.rs + diagnostic unit tests.

## Decision (proposed)

The compiler produces **one diagnostic record**, rendered three ways (human text,
JSON document, LSP later). No second protocol is invented.

Record fields: `schema`, stable string `code` (`HAPL_<DOMAIN>_<NAME>`, never reused,
each with a stable explanation key), `severity`, `message`, `primary` span
(UTF-8 byte range + line/col), `related[]` spans with labels, typed
`expected`/`found`, `contract {kind, expr, span, state: proven|disproven|unknown|malformed}`,
`fixes[] {kind, span, replacement, confidence ∈ machine-applicable|maybe-correct|unsafe}`,
and capped `children[]` (help/note). `--json` emits a **single valid JSON document**
`{schema, diagnostics:[…]}` (fixing rustc's NDJSON flaw); exit non-zero iff any error.

Query surface (same backend, built with the checker, not after): `hapl check`,
`hapl query type|hover|definition|references|contract <file>:<byte>`, plus compact
project-context export for agents. LSP later maps 1:1 onto
publishDiagnostics/codeAction/hover/definition/references.

Fix discipline: agents may auto-apply only `machine-applicable` fixes, and only
followed by a re-check. Diagnostic volume is capped (`--max-diagnostics`); explanations
are on-demand (`hapl explain <code>`), because tokens are the agent's budget.

## Rejected

NDJSON-as-JSON (rustc); bespoke server protocols and numeric-only codes (tsserver);
unconfident suggestion spam; error cascades that hide independent errors (cap and
continue checking independent declarations, Roc/Gleam lesson).

## Consequences

JSON schema versioning becomes a compatibility promise from the first release.
"Agent-friendly" is a measurable claim only after the evaluation harness exists
(ai-tooling note §4: pass@1, repairs-to-green, tokens-to-green, ablation of JSON vs
text and of fix/confidence fields) — build the harness before marketing the property.
No measured evidence currently shows contracts/regularity helping agents; treat as
hypothesis to test, publish negatives.
