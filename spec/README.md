# HAPL Language Specification

Version 0.1.0-draft (2026-12-29). This spec describes the **target** language,
not the legacy 0.2.0 implementation. Status of every section is one of:

- **implemented** — the Rust compiler enforces it and conformance tests pass
  (currently: nothing in the language proper; only driver/diagnostic plumbing)
- **accepted** — decided by ADR, implementation pending
- **proposed** — under evaluation via the candidate corpus

Nothing marked *accepted/proposed* may be claimed as implemented until its
conformance tests exist (see `../PLAN.md` verification log).

| § | Document | Status |
|---|---|---|
| 1 | [Identity & design principles](01-identity.md) | accepted (pending corpus ratification) |
| 2 | [Lexical structure & syntax](02-lexical-and-syntax.md) | proposed → grammar frozen for corpus A |
| 3 | [Types, semantic types & evaluation](03-types-and-semantics.md) | proposed |
| 4 | [Contracts & verification tiers](04-contracts.md) | proposed |
| 5 | [Memory model](05-memory-model.md) | proposed |
| 6 | [Modules, generics & FFI](06-modules-generics-ffi.md) | proposed |
| 7 | [Tooling, formatting & diagnostics](07-tooling-and-diagnostics.md) | accepted (diagnostic record implemented) |
| 8 | [C backend, runtime & ABI](08-c-backend-and-runtime.md) | proposed |
| — | [Candidate-syntax evaluation](candidate-evaluation.md) | corpus evidence for §2 choice |
| — | Corpus programs in [`corpus/`](corpus/) | syntax test inputs (not yet compilable) |

ADRs live in [`../rfcs/`](../rfcs/). Research evidence lives in [`../research/`](../research/).
When implemented behaviour and this spec disagree, the spec-in-repo is wrong and must be
fixed in the same commit as the behaviour — never the other way around silently.
