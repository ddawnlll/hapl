# Getting started

> **Status note (2026):** the active compiler is `haplc`, implemented
> in Goose v2026.6 (Syntax A, C17 backend; ADR-0015). The Rust
> implementation is preserved in git history and v0.1.x tags. Much of
> the older documentation in this site describes the legacy OCaml-era
> language and is kept for historical reference; the normative current
> description is the [language specification](https://github.com/ddawnlll/hapl/tree/main/spec)
> in the repository. This page is the accurate quickstart.

## Install & build the compiler

Requirements: Goose v2026.6 (pinned; see
https://github.com/aardappel/goose/releases) and a C compiler
(`cc`/`clang`/`gcc`, or MSVC `cl`). Then:

```bash
git clone https://github.com/ddawnlll/hapl.git
cd hapl/compiler
make build
export PATH="$PWD/target/goose:$PATH"
make test   # optional: Goose suite + codegen/driver differentials
```

## Your first program

```bash
haplc new demo && cd demo
haplc run
# Hello from HAPL!
haplc test
# PASS tests/smoke_test.hapl
```

`src/main.hapl` contains:

```hapl
from "std/io" use println

pub abstraction main of lambda() -> Int32 {
    println("Hello from HAPL!")
    0
}
```

## Semantic types in 30 seconds

```hapl
pub abstraction UserId of UInt64 opaque
pub abstraction OrderId of UInt64 opaque

pub abstraction Seconds of Int64 opaque
    operators {
        + : (Seconds, Seconds) -> Seconds,
    }
```

`UserId.make(1)` cannot be used where an `OrderId` is expected, and
`Seconds * Seconds` does not exist unless the operator table declares
it. Contracts (`requires`/`ensures`) are checked statically when
possible and with runtime trap checks otherwise — an unproven clause
is reported as **unknown**, never as proven.

## Commands

`haplc --help` is authoritative. The essentials: `new`, `init`,
`build` (project profiles in `hapl.toml`), `run`, `check --json`,
`test`, `fmt`, `query`, `explain`, `fix`, `doc`, `lsp`.
