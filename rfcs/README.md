# RFCs / Architecture Decision Records

Status vocabulary (used in the spec to avoid promising unbuilt behaviour):
**implemented** · **experimental** · **accepted** (decided, not yet built) ·
**proposed** (under evaluation) · **rejected**.

| ADR | Title | Status |
|---|---|---|
| [0001](0001-declaration-syntax.md) | One declaration form; pipes reduced; no token-rewriting preprocessor | implemented |
| [0002](0002-semantic-types.md) | Opaque nominal semantic types, closed operator table, explicit conversion | implemented |
| [0003](0003-contracts.md) | Tiered contracts: folding+intervals default, runtime traps for UNKNOWN, SMT opt-in later | implemented |
| [0004](0004-memory-model.md) | Value ownership + lexical regions + mutable projections; no borrow checker, no GC | implemented |
| [0005](0005-c-backend.md) | Portable C17 backend, checked arithmetic, freestanding-first runtime | implemented |
| [0006](0006-diagnostics-and-agent-api.md) | One diagnostic record, JSON-first; query CLI before LSP | implemented |
| [0007](0007-repository-layout.md) | Rust workspace under `compiler/`; legacy OCaml preserved under `compiler/legacy/ocaml/` | implemented |
| [0008](0008-freestanding-allocator-trap.md) | Freestanding foundation: allocator interface, trap handler, `--nostdlib` linking | implemented (C ABI + HAPL trap wrapper) |
| [0009](0009-allocation-free-clauses.md) | Allocation clauses: verified allocation-free functions + static site budgets | implemented |
| [0010](0010-unsafe-lowlevel.md) | Controlled unsafe surface: raw pointers, volatile MMIO, inline assembly | implemented |
| [0011](0011-atomics-tls-callbacks.md) | Atomics with memory ordering, thread-local/per-CPU storage, callback conventions | implemented |
| [0012](0012-layout-and-c-abi.md) | Exact layout intrinsics + static assertions; stable C ABI / linkage by visibility | implemented |
| [0013](0013-stack-compact-datastacks.md) | Stack-usage reporting, compact references, scoped data stacks | implemented |
| [0014](0014-resource-budgets.md) | Resource budgets: stack/handle clause enforcement | implemented |
| [0015](0015-goose-implementation-language.md) | Implementation language: Goose v2026.6 at full parity, replace-in-place; supersedes the Rust decision | accepted (implementation in progress, goal `mya8pt5b-5s07vr`) |

Ratified 2026-12-29 against the conformance suites cited in each ADR.
ADR-0003 Tier 3 (SMT) remains experimental/opt-in; ADR-0004 drop glue is
the conservative fresh-owned subset documented in spec §5.

Settled by the goal contract itself (not re-litigated here): Goose implementation
language per ADR-0015 (superseding the earlier Rust decision); OCaml replaced; Zig no longer the primary target; portable C as primary
backend; no mandatory GC/VM; HAPL name/identity retained; no destructive history
rewrites or releases without authorisation.
