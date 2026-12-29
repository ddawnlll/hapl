# HAPL Language Specification

Version 0.1.0-draft (2026-12-29). This spec describes the **target** language,
not the legacy 0.2.0 implementation. Status of every section is one of:

- **implemented** — the Rust compiler enforces it and conformance tests pass
  (frontend, types, contracts tiers 0–1, memory checks, MLIR/C backend
  for the documented v1 subset; see each section's deviation notes)
- **accepted** — decided by ADR, implementation pending
- **proposed** — under evaluation via the candidate corpus

Nothing marked *accepted/proposed* may be claimed as implemented until its
conformance tests exist (see `../PLAN.md` verification log).

| § | Document | Status |
|---|---|---|
| 1 | [Identity & design principles](01-identity.md) | implemented (ratified) |
| 2 | [Lexical structure & syntax](02-lexical-and-syntax.md) | implemented (grammar as amended: slice ranges, tuple projections) |
| 3 | [Types, semantic types & evaluation](03-types-and-semantics.md) | implemented (see §3.2) |
| 4 | [Contracts & verification tiers](04-contracts.md) | implemented for Tier 0–1 (+ Tier-2 runtime checks emitted by MLIR); Tier 3 (SMT) experimental opt-in (--verify-smt) |
| 5 | [Memory model](05-memory-model.md) | implemented for checks/decisions (drop glue deviation noted in §5) |
| 6 | [Modules, generics & FFI](06-modules-generics-ffi.md) | implemented (§6.1; same-named top-level declarations qualified per module) |
| 7 | [Tooling, formatting & diagnostics](07-tooling-and-diagnostics.md) | accepted (diagnostic record implemented) |
| 8 | [C backend, runtime & ABI](08-c-backend-and-runtime.md) | implemented (per-module C files under a common header in v1) |
| — | [Candidate-syntax evaluation](candidate-evaluation.md) | corpus evidence for §2 choice |
| — | Corpus programs in [`corpus/`](corpus/) | Syntax A corpus parses/resolves clean in the test suite (frontend.rs); Syntax B is the rejected candidate, kept for evidence |

ADRs live in [`../rfcs/`](../rfcs/). Research evidence lives in [`../research/`](../research/).
When implemented behaviour and this spec disagree, the spec-in-repo is wrong and must be
fixed in the same commit as the behaviour — never the other way around silently.
