# ADR-0007: Rust workspace under `compiler/`; legacy preserved; real CI

Status: implemented (2026-12-29) — Rust workspace under compiler/ (subtree prefix unchanged); legacy OCaml moved to compiler/legacy/ocaml/ via git mv with blame preserved.

## Decision (proposed)

- The Rust compiler lives in `compiler/` as a Cargo package (single crate `haplc` to
  start — no premature crate splitting), so the existing subtree sync
  (`compiler/` → Codeberg `dawn_ll/haplc`) keeps publishing the active compiler.
- Legacy OCaml remains untouched until the Rust compiler compiles the spec's
  hello-world/multi-module corpus; then `git mv compiler/lib compiler/bin …` into
  `compiler/legacy/ocaml/` in its own commit. History is preserved (no rewrites),
  consistent with the goal contract.
- New root-level `spec/`, `rfcs/`, `research/`, `PLAN.md` are monorepo-canonical and
  are not subtree components. The four existing subtree prefixes — `compiler/`,
  `docs/`, `website/`, `vscode/` — are preserved; `scripts/sync.sh` and Woodpecker
  sync keep working unchanged. Review sync/licensing before any prefix change.
- CI that actually builds and tests (today Woodpecker only subtree-pushes) lands with
  the first Rust skeleton: `cargo test`, fmt/clippy checks, later C-backend matrix.
- An untracked nested clone (`hapl/`) exists in the current worktree; it is tooling
  debris, never committed, and gitignored only by explicit owner decision later.

## Consequences

During transition both compilers coexist in `compiler/`; README must state clearly
which is active. The subtree-published `haplc` repo will contain `legacy/ocaml/`
until/unless the owner decides otherwise — acceptable and honest.
