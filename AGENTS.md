# AGENTS.md — working on HAPL

This file is for human contributors and autonomous agents. Read `PLAN.md`
first for current status; read `spec/README.md` for what the language is
supposed to be. If code and spec disagree, fix the spec in the same commit
as the code (or fix the code) — never silently let them drift.

## What this repo is

A monorepo with four subtree-published components (do not rename these
prefixes — `scripts/sync.sh` pushes them to Codeberg):

| Path | What | Stack |
|---|---|---|
| `compiler/` | the active `haplc` compiler + stdlib + runtime + tests | Goose v2026.6 → portable C17 (ADR-0015) |
| `compiler/legacy/ocaml/` | the original OCaml→Zig compiler (reference only, not built) | OCaml/Dune (legacy) |
| `docs/` | VitePress documentation site | VitePress/Bun |
| `website/` | landing site | React/TS/Vite |
| `vscode/` | VS Code extension (grammar + LSP client) | TextMate + TypeScript |
| `spec/`, `rfcs/`, `research/`, `examples/`, `benchmarks/` | this evolution | Markdown + HAPL/C |

Remotes: `origin` = Codeberg (monorepo), `github` = GitHub mirror.
Component subtrees sync to Codeberg via `.woodpecker/sync-repos.yml`.
**Never push, publish, release, or rewrite history without the owner's
explicit authorization.** Local milestone commits on `main` are the norm.

## Build & test (the only supported path now)

```bash
cd compiler
make build                  # goose build src/main.goose -o target/goose/haplc
make test                   # Goose suite (168 checks) + diff_codegen + driver e2e
make fmt                    # goose format over compiler sources
```

End-to-end smoke (from repo root, after `make build`):

```bash
export PATH="$PWD/compiler/target/goose:$PATH"
haplc new /tmp/demo && cd /tmp/demo
haplc run                 # Hello from HAPL!
haplc test                # PASS smoke_test.hapl
```

Requirements: Goose v2026.6 (pinned, ADR-0015; upgrades require
re-running the full suite + bounded-memory harness) and a C11/C17
compiler (`cc`, `clang`, `gcc`, or MSVC `cl`) for `build` and codegen
tests. Codegen differentials skip sanitizer cases when no ASan/UBSan
is available. No network, Rust, OCaml, Zig, or AI service is needed
to build/test HAPL locally. The main-branch oracle-differential CI job
uses the frozen Rust compiler at commit `d074c51` in a temporary external
worktree solely for oracle comparison; it is not part of the Goose build
or shipped compiler. The Rust implementation survives in git history
and the v0.1.x tags only.

## Compiler architecture (compiler/src/)

Single Goose package `haplc` under `compiler/src/haplc/` plus the
`main.goose` driver and one hand-written C spawn shim
(`compiler/src/spawn_shim.c`, linked via `main.build`); stdlib-only
by design (Goose stdlib + `compiler/runtime/` C runtime).

```
loader  → pipeline (shared by CLI + LSP)
  lex_and_parse_with (parser.rs: hand lexer, Pratt parser, depth-guarded)
  → resolve (name validation + did-you-mean fixes)
  → check (rigid nominal types, inference vars, operator tables,
           exhaustiveness; emits expr_types + rendered type names)
  → contracts (Tier 0 malformed/purity, Tier 1 const+interval;
               proven/disproven/unknown — unknown is NEVER proven)
  → hlir (typed program, pipes desugared)
  → memory (DefIds, move/copy decisions, region/inout checks)
  → mlir (C-ready IR: temps, checked ops, contract checks, closures)
  → cgen (deterministic ISO C17 emitter) + runtime/ (hapl_runtime)
```

Driver (`main.rs`): `check|emit-c|build|new|init|run|test|fmt|query|
explain|fix|doc|lsp`. Projects use `hapl.toml` (`[project]`,
`[profile.dev|release]`). One `main` thread runs on a 64MB-stack
worker thread (deep-recursion headroom). Multi-module loading merges
files into one namespace (see spec §6 limitations).

## Invariants you must not break

1. **Nominal identity is rigid.** Unification never unwraps an opaque
   type to its representation. `.raw` is the only escape and is
   module-private in the checker. (The legacy `typecheck.ml` bug —
   categorising via `underlying()` — is the cautionary tale.)
2. **Contract honesty.** States are proven/disproven/unknown/malformed.
   Unknown emits a runtime check (default policy) and a warning
   diagnostic; it must never render as success.
3. **No UB from safe code.** Signed arithmetic goes through checked
   runtime helpers; bare ops only where Tier-1 proof discharges them.
   Generated C must stay `-Wall -Wextra -Werror -Wpedantic` clean and
   UBSan/ASan clean in tests.
4. **Diagnostic codes are forever.** `HAPL_<DOMAIN>_<NAME>` codes are
   never reused or renumbered. New codes go through the registry in
   `spec/07-tooling-and-diagnostics.md` + `explain` text in `main.rs`.
5. **No invented measurements.** Benchmarks/correctness claims need raw
   artifacts on disk (`benchmarks/results/`). Profile before optimizing.
6. **Deterministic output.** Same input → byte-identical C (sorted
   typedefs, no timestamps). New codegen must preserve this.
7. **Spec before claims.** A feature is "implemented" only with passing
   conformance tests; otherwise spec says proposed/accepted. Update
   `spec/` and `PLAN.md` in the same commit as behaviour changes.

## How to add a language feature

1. Spec first: amend the relevant `spec/` section + an ADR in `rfcs/`
   if the decision is architectural.
2. Parser (`parser.rs`, `ast.rs`) + formatter (`fmt.rs`) together —
   every AST form needs printer support or formatting breaks.
3. Checker (`check.rs`), contracts effect (`contracts.rs`), memory
   effect (`memory.rs`) — think about each phase explicitly.
4. MLIR (`mlir.rs`) + C (`cgen.rs`) or an honest
   `HAPL_BACKEND_UNSUPPORTED` diagnostic (never silently wrong code).
5. Tests: compile-pass + compile-fail in `tests/typecheck.rs` (or the
   phase's suite), formatter idempotence, and an e2e run in
   `tests/codegen.rs`/`tests/validation.rs` when it executes.

## How to add a diagnostic

- Pick a code by domain (`LEX/PARSE/RESOLVE/TYPE/CONTRACT/MEMORY/BACKEND/CLI`).
- Attach span, expected/found or contract state where applicable,
  and a `Fix` only when machine-applicable (agents may auto-apply
  those; `MaybeCorrect` exists for spelling suggestions).
- Register the code + explanation (`spec/07` + `explain_code` in main.rs).

## How to add a stdlib API

- Implement in HAPL under `compiler/std/` whenever possible; keep the
  C runtime (`compiler/runtime/`) small and document FFI structs there.
- Error/alloc conventions: fallible ops return `Result[T, E]`; no abort
  in library code; allocation failure is a `Result`, never a trap.
- Add an e2e run to `research/goose-rewrite/driver_e2e.py` (stdlib scenarios).

## Verification checklist (before declaring any task done)

```bash
cd compiler && make build && make test   # Goose suite + diff_codegen + driver e2e
```

Plus the phase-specific suite. Record results in `PLAN.md`
(verification log) and commit per milestone with a clear message.
Unrun checks are recorded as unverified — never claimed.
