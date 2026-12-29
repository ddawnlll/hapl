# Legacy OCaml compiler (historical, not active)

This directory is the original HAPL compiler (OCaml 5.1+/Dune/Menhir →
Zig), preserved verbatim by `git mv` from the pre-2026 layout when the
Rust compiler (see `../../README.md`) became the active implementation.

It is **not built or tested** by the current toolchain/CI. It is kept
for reference: the Core IR envelope idea, semantic-type experiments,
and historical tests live here. The last recorded build in the repo
history (`build_output.txt` at the root in older commits) was red
(Menhir conflicts in the parallel Zig grammar).

Note: three legacy stdlib files (`collections.hapl`, `result.hapl`,
`time.hapl`) were overwritten by their Syntax-A successors in
`compiler/std/` during the rewrite; their original contents remain
available in git history (e.g. `git show 4157624:compiler/std/collections.hapl`).
