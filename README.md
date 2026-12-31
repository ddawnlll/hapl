# HAPL — HOLY Abstractive Programming Language

A semantics-first native programming language: values carry declared
meaning (nominal semantic types, invariants, contracts) that the
compiler checks, compiled by the Goose compiler (v2026.6, ADR-0015) to portable C17 and then
to native executables with stock C toolchains. HAPL is designed for
both human developers and autonomous AI coding agents.

> **Status:** `0.2.0` — the Goose rewrite is complete: full-parity `haplc`
> in Goose (frontend → MLIR → C17), HAPL standard library, toolchain
> (build/run/test/fmt/query/fix/doc/LSP), and validated example programs.
> `0.1.0` (2026-12-29) was the Rust implementation, preserved in git
> history and the v0.1.x tags. The previous OCaml→Zig compiler is preserved under
> [`compiler/legacy/ocaml/`](compiler/legacy/ocaml/) for reference and
> is no longer built. APIs/syntax may still change; see
> [`PLAN.md`](PLAN.md) for the honest limitation list.

[![CI](https://github.com/ddawnlll/hapl/actions/workflows/goose.yml/badge.svg)](https://github.com/ddawnlll/hapl/actions/workflows/goose.yml)

## Example

```hapl
from "std/io" use println

pub abstraction main of lambda() -> Int32 {
    println("Hello from HAPL!")
    0
}
```

```bash
haplc new demo && cd demo
haplc run     # build + execute
haplc test    # run tests/smoke_test.hapl
```

## Highlights

- **Semantic types** — opaque nominal types (`UserId` ≠ `OrderId`,
  `Celsius` ≠ `Fahrenheit`, `MoneyUSD` ≠ `TaxRate`) with validated
  `make` construction, closed operator tables, and explicit named
  conversions. Identity never silently degrades to the representation.
- **Contracts** — `requires`/`ensures` with an honest four-state
  verdict (proven / disproven / unknown / malformed): constant folding
  + interval analysis statically, runtime trap checks for unknowns.
  Unverified is never reported as proven.
- **Memory model without a borrow checker or GC** — value ownership,
  lexical regions, and one-call `inout` mutable projections; `unsafe`
  blocks are the only escape.
- **Portable C backend** — deterministic, readable C17 (checked
  arithmetic, no UB for safe programs), built with cc/clang/gcc/MSVC;
  a minimal freestanding-friendly runtime lives in `compiler/runtime/`.
- **Agent-first tooling** — structured JSON diagnostics with stable
  codes and confidence-rated fixes, `haplc query …`, `context`,
  `explain`, `fix`, and an LSP server over stdio.

## Repository layout

| Path | What |
|---|---|
| [`compiler/`](compiler/) | Active `haplc` (Goose) + HAPL stdlib + C runtime + tests → Codeberg `dawn_ll/haplc` |
| [`compiler/legacy/ocaml/`](compiler/legacy/ocaml/) | Original OCaml→Zig compiler, preserved (not built) |
| [`spec/`](spec/) | Language specification (Syntax A) |
| [`rfcs/`](rfcs/) | Architecture decision records |
| [`research/`](research/) | Repo audit + cited language/compiler research |
| [`examples/`](examples/) | Validation programs (grep, JSON, config, interpreter, httpd, …) |
| [`benchmarks/`](benchmarks/) | HAPL vs C micro-benchmarks with raw results |
| [`docs/`](docs/) | VitePress documentation → Codeberg `dawn_ll/holy-apl-docs` |
| [`website/`](website/) | Landing site (React/TS) → `dawn_ll/holy-apl-website` |
| [`vscode/`](vscode/) | VS Code extension (grammar + LSP client) → `dawn_ll/hapl-vscode` |
| [`PLAN.md`](PLAN.md) / [`AGENTS.md`](AGENTS.md) | Living plan/ledger and contributor+agent guide |

The four component directories are subtree-published to Codeberg
(`scripts/sync.sh`, `.woodpecker/sync-repos.yml`); the monorepo root is
GitHub `ddawnlll/hapl` + Codeberg `dawn_ll/hapl`. Do not rename the
subtree prefixes.

## Getting started

Requirements: Goose v2026.6 (pinned; https://github.com/aardappel/goose/releases)
and a C compiler (`cc`, `clang`, `gcc`, or MSVC `cl` on Windows). No
network/Rust/OCaml/Zig needed.

```bash
git clone https://github.com/ddawnlll/hapl.git
cd hapl/compiler
make build             # goose build src/main.goose -o target/goose/haplc
export PATH="$PWD/target/goose:$PATH"
make test              # Goose suite + codegen/driver differentials

haplc new demo && cd demo
haplc run && haplc test && haplc fmt --check
haplc build --release  # release profile from hapl.toml
```

Single files also work: `haplc build path/to/file.hapl --out exe`.
`haplc --help` lists all commands (`check`, `emit-c`, `query`,
`explain`, `fix`, `doc`, `lsp`, …). Set `$HAPL_STDPATH` if you run the
binary away from the repo and the stdlib isn't found automatically.

## How it works

```mermaid
graph TB
    A[".hapl source (+ imports)"] --> B["Lexer + Pratt parser"]
    B --> C["Name resolution"]
    C --> D["Type checking<br/>(rigid nominal semantic types)"]
    D --> E["Contract tiers 0–1<br/>(proven/disproven/unknown)"]
    E --> F["HLIR (pipes desugared)"]
    F --> G["Memory analysis<br/>(DefIds, move/copy, regions, inout)"]
    G --> H["MLIR (checked ops, contract checks)"]
    H --> I["C17 emitter + hapl_runtime"]
    I --> J["cc / clang / gcc / cl"]
    J --> K["Native executable"]
```

## License

MIT — see [`compiler/LICENSE`](compiler/LICENSE) (the VS Code extension
carries its own copy in [`vscode/LICENSE`](vscode/LICENSE)).
Copyright © 2025 dawn_ll and HAPL contributors.
