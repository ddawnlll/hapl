# RFCs / Architecture Decision Records

Status vocabulary (used in the spec to avoid promising unbuilt behaviour):
**implemented** · **experimental** · **accepted** (decided, not yet built) ·
**proposed** (under evaluation) · **rejected**.

| ADR | Title | Status |
|---|---|---|
| [0001](0001-declaration-syntax.md) | One declaration form; pipes reduced; no token-rewriting preprocessor | proposed |
| [0002](0002-semantic-types.md) | Opaque nominal semantic types, closed operator table, explicit conversion | proposed |
| [0003](0003-contracts.md) | Tiered contracts: folding+intervals default, runtime traps for UNKNOWN, SMT opt-in later | proposed |
| [0004](0004-memory-model.md) | Value ownership + lexical regions + mutable projections; no borrow checker, no GC | proposed |
| [0005](0005-c-backend.md) | Portable C17 backend, checked arithmetic, freestanding-first runtime | proposed |
| [0006](0006-diagnostics-and-agent-api.md) | One diagnostic record, JSON-first; query CLI before LSP | proposed |
| [0007](0007-repository-layout.md) | Rust workspace under `compiler/`; legacy OCaml preserved under `compiler/legacy/ocaml/` | proposed |

Settled by the goal contract itself (not re-litigated here): Rust implementation
language; OCaml replaced; Zig no longer the primary target; portable C as primary
backend; no mandatory GC/VM; HAPL name/identity retained; no destructive history
rewrites or releases without authorisation.
