# Ecosystem (current surface)

What exists today, without embellishment:

- Compiler: Goose v2026.6 `haplc` → portable C17 → native executables
  via cc/clang/gcc/MSVC `cl` (Linux/macOS/Windows release binaries built by CI);
  optional `--freestanding` arena builds and `--sanitize`.
- Standard library: 17 modules under `compiler/std` (`core`, `io`,
  `fs`, `env`, `math`, `collections`, `time`, `result`, `iter`,
  `testing`, `path`, `format`, `process`, `net`, `alloc`, `thread`,
  `json`) implemented in HAPL over a small C runtime.
- Tooling: formatter, linter, `fix`, `doc`, project scaffolding
  (`new/init/build/run/test`), LSP over stdio, VS Code extension.
- No package registry: path dependencies + vendoring (spec §7).

See spec §7–8 for the tooling/backend contract and `PLAN.md` in the
repository for the forward backlog.
