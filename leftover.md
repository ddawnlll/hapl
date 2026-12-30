# Leftover work — Goose rewrite of haplc (goal paused 2026-12-30)

State at pause: branch `main` pushed. Commits:
`7d2b425` G1 oracle/spike/ADR-0015 · `dc6eaec`+`bd853d5` G2 frontend ·
`9f2aef1` G3a checker · `972dbdd` G3b HLIR+contracts ·
`a0fccab` G3 memory/allocfree/stackuse/lint · `a25a55f` G4a MLIR+cgen ·
plus the WIP commit containing this file (capture-hazard fixes +
codegen differential harness). Goal contract: `.pi/goals/` goal
`mya8pt5b-5s07vr` (full parity rewrite Rust → Goose, replace in place,
publish hapl 0.2.0 on GitHub). PLAN.md "Goose rewrite" section is the
ledger; `research/goose-rewrite/spike-findings.md` has spike evidence.

## Done and verified

- **G1 oracle/spike/spec**: Rust oracle binary frozen outside tree
  (`~/hapl-oracle/rust-31fdee4/haplc`, sha256 in
  `research/goose-rewrite/oracle/manifest.json`), baseline cargo suite
  155 tests green, goldens for 41 files/516 artifacts
  (`research/goose-rewrite/capture_goldens.py`), Goose capability
  spike (`experiments/goose-spike/`), ADR-0015
  (`rfcs/0015-goose-implementation-language.md`).
- **G2 frontend**: Goose package `compiler/src/haplc/`
  (cx/diag/lexer/parser/resolve/fmt) + dev shim
  (`compiler/src/main.goose`: `frontend-check`, `fmt`).
  Ported tests 98/98 at G2 (suite now 168/168). Diagnostics and
  formatter byte-identical to oracle on corpus+stdlib+examples
  (`research/goose-rewrite/diff_frontend.py`, log `diff-frontend.log`),
  except 3 asserted loader-absence divergences (a2 MODULE_PRIVATE,
  a3 IMPORT_NOT_FOUND, resources UNDEFINED_VARIANT 'NotFound' —
  close when loader lands in G5) and the datastructures oracle-crash
  divergence (oracle binary aborts with stack overflow on
  `examples/datastructures.hapl`; Goose shim exits clean — the fix
  must be *verified*, see G6).
- **G3 semantics**: ty/check/contracts/HLIR/memory/allocfree/
  stackuse/lint ported. Ported typecheck+memory+alloc+budget+lint
  tests green (suite **168/168** in `compiler/tests-goose/`).
  Contract states verified (a2 exactly 2 unknown warnings,
  disproven-at-call, impure=malformed, proven-by-constant).
  Shim `check` runs the full gated pipeline; corpus a1/a4 JSON
  matches oracle exactly modulo the driver
  `HAPL_NOTE_CODEGEN_AVAILABLE` note (G5). **SMT translation is
  ported but solver execution is stubbed** (returns UNKNOWN) —
  needs the G5 spawn shim; default is off unless
  `HAPL_VERIFY_SMT=1` / `--verify-smt`.
- **G4a backend (partial)**: `mlir.goose` (full lowering) +
  `cgen.goose` (deterministic C17, eq/vec/drop/copy helpers).
  Generated C for corpus **a1** and **examples/freestanding** is
  **byte-identical** to oracle goldens. Shim gained `emit-c`.
  Codegen harness `research/goose-rewrite/diff_codegen.py`:
  hello/arithmetic/overflow-trap/semantic-ops/enum-try/contracts/
  generic-identity/interpolation/struct-with PASS (compile+run
  under `-Wall -Wextra -Werror -Wpedantic`).

## Known bugs (fix first, in this order)

1. **Recursive-enum stack overflow (checker)** — repro:
   `pub abstraction IntList of enum { Nil, Cons(Int64, IntList), }`
   + any use (e.g. `sum_list(IntList.Nil)` in `/tmp/rec2.hapl` style,
   see diff_codegen `recursive_enum` case): Goose shim dies with
   `native call stack overflow` during `check`. Bisected: crashes in
   checker phase (frontend-check is clean). Trace showed `prune_ty`
   cycling with growing `cx.ctys` (Nominal→Fn→Nominal→Int64…): the
   kids-list walk in `prune_ty` (ty.goose) is the prime suspect —
   it mutates/links `cx.kids` while walking `t.kid0`, and nested
   prune calls append to the same store. Check the linked-list
   traversal (`cur = cx.kids[cur].next` after pushes) and any
   shared-list aliasing. Rust's prune clones finite trees and
   terminates. Also audit `substitute_params`/`occurs_ty` kids walks
   for the same pattern.
2. **For-loop prelude inside body** — `lower_for_tail` in mlir.goose
   appends the iter/idx Lets into the body list (`bh`) instead of
   the outer list, producing C where `v_idx_N` is used in the while
   condition before declaration (`loops_for` codegen case fails to
   compile). Fix list routing: iter/idx Lets → outer `head/tail`;
   elem temp + binds + body → body list.
3. **Literal `\n` in drop-helper output** — `drop_field_stmts` in
   cgen.goose emits the two characters `\`+`n` instead of newline
   between field-drop statements (see `drop_glue` harness failure:
   `hapl_drop_string(&(v->label));\n    hapl_drop_buffer...` in C).
   The separator string in the Goose source is double-escaped;
   fix to a real newline escape. Audit other `\n` in cgen.goose
   format strings written via python patches (eq/vec helpers use
   heredoc-written `\n` which is correct — verify by byte-diffing
   generated helpers once bug 1/2 are fixed).
4. **Harness/env issues (not compiler bugs)**:
   - `sanitizers_clean` + `drop_glue` need libasan/libubsan; this
     machine lacks them (`ld: cannot find -lasan`). Rust suite
     probes `sanitize_available()` and skips — harness should do
     the same probe-and-skip.
   - `checked_helper_present` harness case links a main-less
     program; switch it to compile-only (`cc -c`) like Rust.
   - `conformance_min_of_builtin_and_custom` needs the loader
     (std/core `OrderedInt`/`Comparable` conformance) — G5.

## Remaining work

### G4 finish (backend)
- Fix bugs 1–3 above; rerun `diff_codegen.py` to all-PASS
  (with sanitize probe-skip).
- Emit-c byte differentials vs goldens (`manifest.json`): a1 and
  freestanding already identical. All other files need the loader
  (G5) — stdlib-importing programs' C will differ until then.
- Port remaining tests/codegen.rs cases not yet covered (all are
  in diff_codegen.py; `driver_build_end_to_end` belongs to G5's
  `build` command).

### G5 driver + loader (next big chunk)
- **Loader** (`loader.rs` port): multi-file loading, std resolution
  (`find_std_root`: `$HAPL_STDPATH` → CWD `compiler/std`/`std` →
  exe-relative `../../std`), module stems (sanitize(file_stem),
  dedup `__{i}`, fallback `module{i}`), merged namespace + collision
  qualification, comments collection. Closes the 3 G2 loader
  divergences and unblocks full goldens differentials.
- **Spawn shim (the one new hand-written C)**: Goose stdlib has no
  subprocess API. Small C file in `compiler/src/` linked via
  `main.build` sidecar (`c_sources`): argv-blob (NUL-separated)
  fork/execvp + wait-status decode + stdin/stdout/stderr file
  redirection + cwd; `getcwd` via fixed-buffer out-param (avoid
  `gs_bld_append` ABI). Windows: CreateProcess quoting. Needed by
  `build`/`run`/`test` (cc/cl invocations, running built programs)
  and SMT solver execution (`$Z3 -smt2 -in`, script via stdin file).
- **Driver** (`main.rs` port): `check` (project-aware via
  `hapl.toml`, `--json`, `--verify-smt`, NOTE_CODEGEN_AVAILABLE
  on success), `emit-c`, `build` (profiles dev/release, cc/cl
  flags, `--sanitize`, `--freestanding`, `--nostdlib`, `-O*`),
  `run`, `test` (discovery + text/JSON reports), `new`/`init`,
  `fmt` (in-place; `--check`), `query type|symbols|definition|
  references|contract|context` (+`stack`?), `explain`, `fix`,
  `doc`, `lint` (+`--deny-warnings`), `clean`, `lsp` (stdio
  JSON-RPC). Pipeline gating mirrors pipeline.rs (each stage stops
  on prior errors; see committed pipeline order in PLAN/spike notes).
  64MB-stack worker thread in Rust — Goose equivalent unneeded if
  walks are depth-guarded (parser limits already ported), but the
  recursive-enum bug shows native-stack assumptions must be tested.
- Port tests/toolchain.rs, tests/stdlib.rs, tests/validation.rs,
  tests/hardening.rs, tests/kernel.rs (remaining) to a Goose-era
  harness (extend `compiler/tests-goose/` + python harnesses);
  any test not ported must be individually justified in PLAN.md.
- `compiler/Makefile`: switch `build`/`test` to goose
  (`goose build src/main.goose`), drop cargo targets at cutover.

### G6 bounded-memory harness
- Timeout + RSS-capped runs (script + raw results on disk, e.g.
  `benchmarks/results/`) over corpus/stdlib/examples via the
  *binary* (not in-process) plus pathological inputs (deep nesting,
  huge generated expressions, malformed/binary files,
  `datastructures.hapl` specifically). Document Goose
  `--stack-reserve` behavior (2G default; abort inside reserve
  instead of machine OOM). This is the evidence that the original
  90 GB incident class is closed.

### G7 release 0.2.0
- Remove Rust from `compiler/` (`src/*.rs`, `Cargo.toml`,
  `compiler/legacy/` decision per ADR-0015 replace-in-place),
  version bump 0.2.0, sync spec/PLAN/AGENTS/README/docs to Goose
  reality, full verification checklist (suite + differentials +
  memory harness + grep tree for `.rs`/Cargo/hand-written C
  outside `compiler/runtime/` + spawn shim).
- Push `main`, tag `v0.2.0`, GitHub Release on
  `github.com/ddawnlll/hapl` with source + Linux/macOS/Windows
  binaries via CI (CI must install pinned Goose v2026.6 from the
  official release archive + verify `SHA256SUMS`). Smoke-run the
  Linux asset; label unverified platforms honestly. Owner
  authorization for this push/tag/release already given in the
  goal contract; Codeberg subtree sync is OUT of scope unless
  re-authorized.

## Notes / gotchas discovered (save re-derivation time)

- Goose §7.8: functions in a recursive call cycle must be declared
  `recursive fn`, and no growable local may be live across a cycle
  call. Scalars, slices, and references are fine. Dictionaries
  can't be locals across cycle calls — use Cx/LW-owned stacks with
  mark/truncate (subst frames, env logs, scope stacks).
- Goose §5.2: dictionary optionals (`dict.get`) may not be held
  across calls that may mutate the dict — extract to plain i64 in a
  short scope first.
- Goose evaluation order: `arr[side_effecting_index()]` captures
  the array (incl. length) BEFORE evaluating the index — hoist
  indices that append (`ctys[prune_ty(...)]` crashed this way).
- Goose struct rules: resizable fields must be last, many-field
  stores need `root struct`; root structs are owned by variables,
  never returned by value. `guard` and `block` and `var` are
  keywords (can't be identifiers/locals/params).
- Namespaced stdlib: `json::parse` (takes doc/decoded pools);
  `dictionary.each()` gives `(key, &val)`; `sort` comparator is
  `a < b` for ascending; `<` doesn't work on slices (use a
  lexicographic helper).
- Differential comparisons of diagnostics must use identical
  invocation (CWD matters: oracle std-root discovery is
  CWD-sensitive — run from repo root).
- Rust HashMap iteration order is nondeterministic; where Rust
  iterates maps to emit diagnostics (e.g. memory use-after-move
  grouping), Goose deterministic order may differ in *ordering* —
  compare diag sets where order is not contractual, but keep
  byte-exact C output (already proven on a1/freestanding).
