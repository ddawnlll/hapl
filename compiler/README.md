# haplc — the HAPL compiler (Rust)

The active HAPL compiler: Rust frontend → MLIR → portable C17 → native
executable via your stock C toolchain (cc/clang/gcc/MSVC `cl`).

```bash
cargo build        # target/debug/haplc
cargo test         # full suite incl. e2e C compile+run tests
cargo fmt --check && cargo clippy --all-targets -- -D warnings
```

Typical use (see `../spec/07-tooling-and-diagnostics.md` for the full CLI):

```bash
haplc new demo && cd demo
haplc run            # build + execute src/main.hapl
haplc test           # run tests/*_test.hapl
haplc check src/main.hapl --json
haplc emit-c src/main.hapl --out build_c
```

Layout: `src/` (lexer/parser/checker/contracts/memory/MLIR/C-emitter/
LSP/formatter — single crate, std-only), `runtime/` (minimal C runtime:
checked arithmetic, arena, strings, hosted fs/env/time/sockets),
`std/` (standard library written in HAPL), `tests/` (conformance +
e2e suites), `legacy/ocaml/` (the original OCaml→Zig compiler,
preserved for reference; not built).

Architecture and invariants: see `../AGENTS.md` and `../spec/`.
Current status and limitations: `../PLAN.md`.
