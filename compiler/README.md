# haplc — the HAPL compiler (Goose)

The active HAPL compiler (ADR-0015): Goose frontend → MLIR → portable
C17 → native executable via your stock C toolchain (cc/clang/gcc/MSVC
`cl`). Goose v2026.6 is pinned; the Rust implementation lives in git
history and the v0.1.x tags.

```bash
make build        # goose build src/main.goose -o target/goose/haplc
make test         # Goose suite (168 checks) + codegen/driver differentials + e2e
```

Typical use (see `../spec/07-tooling-and-diagnostics.md` for the full CLI):

```bash
haplc new demo && cd demo
haplc run            # build + execute src/main.hapl
haplc test           # run tests/*_test.hapl
haplc check src/main.hapl --json
haplc emit-c src/main.hapl --out build_c
```

Layout: `src/` (Goose sources: `main.goose` driver + `haplc/` package
with lexer/parser/checker/contracts/memory/MLIR/C-emitter/LSP/
formatter/loader/spawn), `src/spawn_shim.c` (the one hand-written C
shim, linked via `main.build`), `runtime/` (minimal C runtime:
checked arithmetic, arena, strings, hosted fs/env/time/sockets),
`std/` (standard library written in HAPL), `tests-goose/` (in-process
Goose suite), `legacy/ocaml/` (the original OCaml→Zig compiler,
preserved for reference; not built).

Architecture and invariants: see `../AGENTS.md` and `../spec/`.
Current status and limitations: `../PLAN.md`.
