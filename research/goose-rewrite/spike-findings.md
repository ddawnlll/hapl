# Goose rewrite — oracle freeze and capability spike findings

Date: 2026-12-30. Goal: `mya8pt5b-5s07vr` (task `spike-oracle-spec`).
Evidence paths below are repo-relative unless absolute (`~/hapl-oracle/…`).

## 1. Rust oracle frozen (pre-rewrite behavior, incl. its bugs)

| Fact | Evidence |
|---|---|
| Baseline commit | `31fdee49127aba10bcd5dafaa83ce69b8a5fce60` (`git rev-parse HEAD`) |
| Baseline test suite | `cargo build` + `cargo test` exit 0; **155 tests pass** (17+18+9+6+26+14+21+12+20+12 across suites, 0 failed) — `research/goose-rewrite/baseline-cargo.log` |
| Oracle binary | `~/hapl-oracle/rust-31fdee4/haplc`, sha256 `d8ca9095ee601d5f5fa93b2ee86b1e7a9b6b1d4a5b0acfea8828f9430f58ec48` (built from the tree above, stored **outside** the release tree per goal contract) |
| Goldens | `research/goose-rewrite/capture_goldens.py` over 41 files (spec corpus a1–a4+b1–b4, `compiler/std/*.hapl`, `examples/*.hapl`, `examples/multi/src/*.hapl`): per file `check --json` (exit/stdout/stderr) + `emit-c` (exit/stdout/stderr + every generated file). **516 artifacts, ~3.9 MB** in `research/goose-rewrite/oracle/goldens/`, sha256 index in `research/goose-rewrite/oracle/manifest.json` |

Oracle anomalies recorded as golden truth (the Goose port must reproduce
or explicitly fix-and-justify each; silently "improving" behavior breaks
the differential):

1. **`examples/datastructures.hapl` aborts the shipped binary.** Both
   golden capture and an independent retry (`haplc check /tmp/ds.hapl`)
   exit 134 (SIGABRT) with `thread '<unknown>' has overflowed its stack /
   fatal runtime error: stack overflow, aborting`. The in-process
   library test (`datastructures_self_checks_pass`, calling
   `pipeline_mir` directly) passes, so this is a shipped-binary-only
   failure — unbounded recursion somewhere on the CLI path. This is the
   same failure family as the owner's machine-killing OOM report (for
   which no repro input exists): recursion/allocation growth with no
   ceiling. The Goose port's iterative/depth-capped walks plus the
   bounded-memory harness (task `memory-bounds-harness`) must include
   this exact file via binary invocation.
2. **Corpus a2/a3 fail standalone-file `check`.** a2: 
   `HAPL_RESOLVE_MODULE_PRIVATE 'EmptyError' is not imported` (exit 1);
   a3: `HAPL_RESOLVE_IMPORT_NOT_FOUND module has no declaration
   'IoError' to import` (exit 1). The Rust tests still pass because they
   do not invoke standalone `check` on these files the same way. Goldens
   record standalone behavior; differentials must use identical
   invocations.

## 2. Goose toolchain (pinned)

`goose v2026.6 (runtime 7dae532b125a)` on PATH; `goose toolchain`:
gcc via `/usr/bin/cc`, cmake 4.5.1, git 2.56.1, `GOOSE_HOME=~/.goose`.
Stdlib sources/samples read from the install tree
(`~/.local/goose-v2026.6-linux-x64/{stdlib,samples,docs}`) plus
https://aardappel.github.io/goose/ . Goose compiles to one C file;
`goose build file.goose` links a C compiler; a `<name>.build` sidecar
next to the source lists extra C (`c_sources = [...]`).

## 3. Probe results (`experiments/goose-spike/`, `run_spike.sh`, log `spike-results.log`)

| Probe | Question | Result |
|---|---|---|
| `spike_haplc.goose` | Driver skeleton: args, `read_file`/`write_file`/`make_dir`, `write_stdout/stderr`, `exit(n)`, JSON diagnostics, emit-c→cc→run | **Pass.** `check` corpus a1 → `{"schema":1,"diagnostics":[]}` exit 0; broken braces → JSON diag exit 1; missing file → stderr diag exit 1; `emit-c` writes C, `cc -Wall -Wextra -Werror` builds it, run prints `Hello from HAPL!` |
| `probe_extern.goose` (+`.build`, `probe_rt.c`) | `extern fn` to sidecar C and to the real `compiler/runtime/hapl_runtime.c` | **Pass.** `probe_add(2,3)=5`, `hapl_add_i64(40,2)=42` via `goose build` sidecar linking |
| `probe_spawn.goose` (+`spawn_shim.c`) | Subprocess spawn (no stdlib API exists) | **Pass (probe shape).** `system(3)` shim returns decoded exit status 0 and 7; capture via redirection + `read_file`. Production must use fork/execvp argv (no shell string) — see §4 |
| `probe_rec_bad.goose` | Growable local held across recursive call | **Rejected by Goose as designed**, exact error: `dive calls into its recursive cycle while non-fixed-size local acc … is in scope (§7.8): end its scope before the call` |
| `probe_rec_ok.goose` | `recursive fn` descent holding no growable across the call (globals for text/cursor) | **Pass**, incl. 100k and **1,000,000-deep** nesting, exit 0 |
| `probe_rec_iter.goose` | Explicit-stack iterative walk | **Pass**, incl. 1M-deep nesting |
| `probe_json_dict.goose` | LSP primitives: `json::parse/member/as_string/as_i64`, `json::format_string`; `dictionary<u8[:],i64>` keyed by slices into one owned buffer | **Pass.** Parses an initialize request, formats escaped diagnostic JSON, dict counts over interned slices. API notes: namespaced stdlib is `json::…`; `json::parse(text, docpool, decoded)` takes pools; `dictionary.get` returns an optional |

## 4. Design consequences for the port

- **Recursion protocol (parser/checker/tree walks):** mutually recursive
  functions must be declared `recursive fn`; no growable local may be
  live across a recursive-cycle call (§7.8). Established patterns:
  (a) state that outlives recursion lives outside the cycle — globals,
  a caller-owned struct passed by reference, or `slot_pool`/`slice_pool`
  (stdlib `slot_pool.goose`, sample `26_file_tree.goose`);
  (b) results are built into a caller-supplied destination or returned
  scalars/small fixed structs; (c) deep/error paths use the
  `return … from f` cross-frame error return (sample `17_calc.goose`)
  or an explicit status field in the state struct. Parser depth guards
  (Rust parity) stay regardless — Goose recursion *can* go 1M deep
  natively, but HAPL semantics require the same depth diagnostics as
  the oracle, not Goose's limits.
- **Strings/symbols:** one owned text buffer per compilation + slices
  into it as `dictionary<u8[:], _>` keys (sample `15_word_freq.goose`
  shape) replaces the Rust interner; no per-string heap objects exist
  to leak.
- **The one new hand-written C:** Goose stdlib has no process spawn, so
  `compiler/src/` gets a small POSIX/Windows shim (fork/execvp argv
  form, wait-status decoding, optional stdout/stderr capture to files
  or inherited) exposing e.g. `spawn_status(argv…)`/`run_capture` to
  Goose via `extern fn`, linked through a `.build` sidecar. This plus
  `compiler/runtime/` is the entire hand-written-C budget. Shell-string
  `system()` (probe only) is **not** acceptable for production: argv
  form avoids quoting/injection bugs from user paths.
- **JSON:** stdlib `json` namespace (`json::parse` with caller pools,
  `json::format_string`, `json::member`, `json::as_*`) covers `check
  --json`, `query`, `fix`, `test --json`, and LSP framing. LSP itself
  is a single-threaded stdio loop (`read_line`/`write_stdout`); Goose
  `thread_fn` workers (separate programs, typed queues) are unnecessary.
- **Memory ceiling:** Goose data stacks reserve 2 GB address space per
  stack by default (`--stack-reserve` to change), committed as used;
  scope-exit reclaim is O(1). Unbounded growth aborts inside the
  reserve instead of taking the machine with it — but a logic loop
  still loops, hence the mandatory bounded-memory harness with
  timeout+RSS caps (incl. `datastructures.hapl` via the binary).
- **Build shape:** `goose build compiler/src/main.goose -o haplc` with
  sidecar `compiler/src/main.build` listing the spawn shim;
  `compiler/Makefile` wraps it (`build`/`test` targets). Release CI
  must install pinned Goose v2026.6 (official release archive +
  `SHA256SUMS` verification per Goose install docs) on each platform.

## 5. Risks / unverified

- Whole-program Goose compile of a ~28k-line compiler: compile time and
  Goose specialization blowups (generics/`recursive fn` cycles) not yet
  measured at scale — frontend task is the first real test.
- Windows: spawn shim (`CreateProcess` vs `fork/execvp` doesn't exist),
  MSVC `cl` invocation by haplc build parity, and Goose-on-Windows CI
  are all unverified until release task; label honestly if unbuilt.
- Byte-identical C: rests on porting emitter ordering/logic exactly;
  Goose string iteration/format behavior must be checked against
  oracle goldens per phase, including float formatting in JSON.
- Goose stdlib `os` offers `list_dir` sorted bytewise and `env`, but
  no cwd getter found in `os.goose` (89 lines, read in full): relative
  path handling relies on the C runtime's cwd; absolute-path needs
  (project discovery, `$HAPL_STDPATH`) may require one more shim call
  (`getcwd`) — decide in loader port, note in ADR consequences if added.
