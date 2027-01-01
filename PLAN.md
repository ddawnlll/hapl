# HAPL Evolution — Durable Plan & Ledger

Canonical long-horizon plan for the goal in `.pi/goals/` (goal id `my8vwbr1-i4ci4d`).
Update this file every working turn: status, decisions, test evidence, next actions.
If this file and the goal state disagree, the goal contract wins; fix this file.

## North star

Evolve HAPL into a coherent, semantics-first native language (Goose compiler — formerly Rust,
see ADR-0015 → portable C11/C17 → native executables) for humans and autonomous AI agents. OCaml and mandatory
Zig are replaced. Backward compatibility with the experimental 0.2.0 syntax is secondary
to coherence. No releases, no destructive history rewrites, no external publishes without
owner authorisation.

## Layout decisions (provisional, ratify in ADRs)

- New Rust workspace lives under `compiler/` so the existing subtree sync
  (`compiler/` → Codeberg `dawn_ll/haplc`, see `scripts/sync.sh`) keeps working.
- Legacy OCaml is **not** deleted early. It moves to `compiler/legacy/ocaml/` via
  `git mv` only when the Rust compiler passes the hello-world/spec corpus (task 3+).
- `spec/`, `rfcs/`, `research/` at repo root (monorepo-canonical; not subtree-pushed).
- Preserve the four subtree prefixes: `compiler/`, `docs/`, `website/`, `vscode/`.

## Task ledger

| # | Task (goal id) | Status | Evidence / notes |
|---|---|---|---|
| 1 | `audit-and-research` | **complete** (2026-12-29) | `research/audit-current-state.md` + 5 cited research notes (`semantic-types`, `contracts-verification`, `memory-model`, `c-backend`, `ai-tooling`) + synthesis (`research/synthesis.md`) + ADRs 0001–0007 (`rfcs/`, all *proposed* pending task 2 ratification). Rust 1.101.0 + rustfmt/clippy installed via rustup. |
| 2 | `language-identity-spec` | **complete (v0.1 draft)** 2026-12-29 | `spec/` §§1–8 + `candidate-evaluation.md` + corpus (4 programs × 2 syntaxes, `spec/corpus/`). Decision: adopt Syntax A "Abstraction form" (mitigations: inference-optional annotations, lambda-sugar). ADRs remain *proposed* until implementation conformance tests ratify them — spec currently implemented only for diagnostic plumbing. |
| 3 | `rust-compiler-frontend` | **complete (frontend milestone)** 2026-12-29 | Lexer (`src/lexer.rs`), AST (`src/ast.rs`), recoverable Pratt parser (`src/parser.rs`), name resolution (`src/resolve.rs`) against `spec/02` (incl. trailing-`opaque`, `repr(C)`, extern). `check` runs lex→parse→resolve; clean files yield honest `HAPL_INTERNAL_TYPECHECK_NOT_IMPLEMENTED` warning, exit 0; errors exit 1 with structured JSON/human diagnostics. 25 tests pass (16 unit + 9 integration incl. Syntax-A corpus parse+resolve clean, golden token stream, prefix no-panic). fmt/clippy clean. |
| 4 | `type-system-semantics-contracts` | **complete (milestone)** 2026-12-29 | `src/ty.rs` rigid nominal types + inference vars (numeric/float constrained, defaulted at boundaries); `src/check.rs` declaration tables (opaque/struct/enum/interface), operator-table enforcement (operand unification — Celsius+Fahrenheit, Seconds*Seconds rejected), `make` (Result iff invariant), struct `which`/`with`, variants, generic instantiation preserving nominal identity, bounded-method dispatch (`Comparable.compare`), exhaustiveness, pipe checking; `src/contracts.rs` Tier 0 (impure/misplaced-old/div-by-unproven ⇒ malformed) + Tier 1 (const folding + f64/i128 intervals; proven/disproven/unknown at call/return/make sites); `src/hlir.rs` typed program + pipe desugaring. 19 conformance tests (`tests/typecheck.rs`) incl. corpus a1–a4 clean. **Known limits:** imported names are permissive stubs (Error-typed), float intervals are f64-approximate, no DefId locals yet (task 5), operator custom impls checked shallowly, no SMT (Tier 3 later). |
| 5 | `memory-model-analysis` | **complete (milestone)** 2026-12-29 | `src/memory.rs`: binder DefIds + resolutions, mutability/`inout` place+disjointness, move/copy decisions (last-use, loop-conservative, branch-aware use-after-move), region-escape checks (closures + slices), mutable-capture escape check. 14 tests in `tests/memory.rs`; corpus a3 clean. **Known limits:** textual-order liveness (not full CFG), slice-base tracking direct assignments only, drop glue not yet emitted (backend task 6; arena has no per-value frees in v1). |
| 6 | `c-backend-runtime` | **complete (milestone)** 2026-12-29 | MLIR (`src/mlir.rs`: temps for match/if/try, checked arithmetic, contract checks from Tier-1 sites, tagged unions, pointer-wrapped recursive payloads, closures w/ env structs, generic instantiation) + C17 emitter (`src/cgen.rs`) + minimal runtime (`compiler/runtime/`, hosted + freestanding compile-clean) + driver `emit-c`/`build` (cc/clang flags, MSVC cl basic path, `--sanitize`, `--freestanding`). 15 codegen tests compile+run real programs (hello, overflow trap, semantic ops + custom impl, Result/?, loops, contracts, generics, interpolation, recursive enums, sanitizers, freestanding objects, driver e2e). **Known limits:** single-file modules only; lambda values only in stmt/tail positions; no interface-conformance or Vec/slice-get codegen yet; `with` duplicates complex base exprs; no drop glue (arena leaks by design in v1). Legacy OCaml still in place — move pending multi-module support (task 8). |
| 7 | `standard-library` | **complete (milestone)** 2026-12-29 | `compiler/std/` in Syntax A: core (error types), io (print/println, UTF-8 validation+decode, text helpers, trim), fs (read/write/exists via runtime FFI structs), env (args/get_env), math (checked int helpers incl. gcd/pow), collections (slice algorithms), time (monotonic clock), result (generic combinators). Multi-module loader (`src/loader.rs`, shared interner, per-file ExprId offsets, `std/` resolution + `$HAPL_STDPATH`). Slice-range syntax `xs[lo..hi]` + array→slice coercion added to spec/parser/checker/MLIR. 9 stdlib e2e tests. **Known limits:** merged-program namespace (no per-module privacy yet), Vec is runtime-backed for args only (no Vec methods/push yet), `split` not implemented, UTF-8 case mapping is ASCII-only in io helpers. |
| 8 | `toolchain-and-ai-dx` | **complete (milestone)** 2026-12-29 | Driver commands: `new/init` (scaffold), project-aware `build` (hapl.toml profiles dev/release, target/), `run` (args after `--`), `test` (tests/ + src/*_test.hapl discovery, built+run, text/JSON reports), `fmt` (AST printer w/ comment reinsertion, `--check`, idempotent on corpus+stdlib), `query type|symbols|definition|references|contract|context` (JSON schema 1), `explain`, `fix` (resolver did-you-mean fixes, `--dry-run`/`--all`, recheck-by-design), `doc` (HTML from `##` comments), `lsp` (stdio JSON-RPC: diagnostics/hover/definition/references, tested over the wire). Shared pipeline extracted to `src/pipeline.rs`; per-expression rendered type names in checker output. VS Code extension updated for Syntax A (grammar, config, TS LSP client compiles clean with tsc; node_modules/out gitignored). 91 tests total. **Known limits:** project entry is single-file (+imports); LSP documents analyzed via temp mirror (relative imports approximate); positions count UTF-8 bytes not UTF-16 units; go-to-definition is name-based (top-level exact, locals heuristic); formatter relocates in-expression comments to stmt boundaries; contract policy in manifest is recorded but not yet wired into the analyzer (always check-unknown semantics). |
| 9 | `validation-programs-benchmarks` | **complete (milestone)** 2026-12-29 | examples/ (cli-grep, config-tool, JSON parser/serializer + round-trip self-test, expression interpreter, domain-model, FFI demo, loopback httpd over socket FFI, freestanding, multi-module hapl.toml project) all built+run in tests/validation.rs (10 tests: live HTTP probe over TcpStream, freestanding object compile, multi-module project build in a temp copy). benchmarks/: bench.hapl vs baseline.c outputs identical; run_benchmarks.sh preserves raw results (HAPL 4.16ms vs C 1.83ms median @scale1 on this machine — checked arithmetic/arena costs are real and recorded, no superiority claimed). Vec[T] (vec_new/push/pop/get/len/index) implemented across checker/MLIR/cgen helpers to support these programs. |
| 10 | `testing-quality-docs-repo` | **complete (milestone)** 2026-12-29 | Hardening suite (tests/hardening.rs: 300-iteration mutation fuzz no-panic, depth-guard diagnostics, generated-expression property vs interpreter, cc/clang/gcc × -O0/-O2 differential, sanitizer O0/O2 parity); parser depth guard + 64MB-stack driver thread (fuzz found a depth-underflow bug, fixed with saturating resets); CI matrix now ubuntu+macos+windows (remote run unverified — no push without owner authorization); legacy OCaml moved to compiler/legacy/ocaml/ via git mv (history/blame preserved, subtree prefix compiler/ unchanged); AGENTS.md + compiler/Makefile + new compiler/README; root README rewritten for Rust/C17 reality; docs getting-started/index updated with legacy-status honesty note; spec honesty pass (implemented statuses, drop-glue deviation, merged-module limitation, conforms pending, tuple projections + conversion intrinsics documented); independent-developer walkthrough verified manually + in tests (new→fmt--check→build→run→test). **106 tests pass total; fmt/clippy clean.** |

## Goose rewrite (goal `mya8pt5b-5s07vr`, owner-confirmed 2026-12-30)

Full parity rewrite of `haplc` from Rust to Goose (v2026.6), replacing `compiler/`
in place; release is hapl 0.2.0 on GitHub. Owner authorization for this goal:
push `main` + tag `v0.2.0` + GitHub Release (source + binaries as CI allows) on
`github.com/ddawnlll/hapl` only. No repro exists for the reported 90 GB run;
the contract substitutes a bounded-memory regression harness. ADR-0015
supersedes the Rust implementation decision (0001 row below).

| # | Task | Status | Evidence / notes |
|---|---|---|---|
| G1 | `spike-oracle-spec` | **complete** 2026-12-30 | Oracle binary from `31fdee4` at `~/hapl-oracle/rust-31fdee4/haplc` (sha256 `d8ca9095…f58ec48`); baseline `cargo test` 155 pass (`research/goose-rewrite/baseline-cargo.log`); goldens for 41 files / 516 artifacts in `research/goose-rewrite/oracle/` (`capture_goldens.py`, `manifest.json`); Goose spike probes all pass in `experiments/goose-spike/` (`run_spike.sh`, `spike-results.log`) — see `research/goose-rewrite/spike-findings.md`. Recorded oracle bugs: shipped binary aborts (stack overflow, exit 134) on `examples/datastructures.hapl`; corpus a2/a3 fail standalone `check`. ADR-0015 filed. |
| G2 | `frontend-goose` | **complete** 2026-12-30 | Goose package `compiler/src/haplc/` (cx/diag/lexer/parser/resolve/fmt) + dev shim `compiler/src/main.goose` (`frontend-check`/`fmt`); ported tests `compiler/tests-goose/frontend_test.goose` 98/98; differential vs oracle (`research/goose-rewrite/diff_frontend.py`, log `diff-frontend.log`): fmt byte-identical on corpus+stdlib+examples (37 files), lex/parse/resolve JSON subsets identical except 3 asserted loader-absence divergences (a2 MODULE_PRIVATE, a3 IMPORT_NOT_FOUND, resources UNDEFINED_VARIANT NotFound — loader lands in G5) and the known datastructures oracle-crash divergence (Goose exits 0). fmt idempotence verified on corpus+stdlib. Linked-list kids design (no range corruption); `recursive fn` marks per Goose §7.8. |
| G3 | `checker-contracts-memory-goose` | **complete** 2026-12-30 | ty.goose (arena types, prune/unify via subst frame stacks, LP64 layout/field offsets) + check.goose (rigid nominal unification, all intrinsics/method dispatch/conformance/exhaustiveness) + contracts.goose (Tier0/1, ClauseSites; SMT translation ported, execution deferred to G5 spawn shim) + hlir.goose (in-place pipe desugar) + memory.goose (DefIds, move/copy, inout places, escapes) + allocfree.goose + stackuse.goose (worst=48 exact in tests) + lint.goose. Ported tests/typecheck.rs + tests/memory.rs + kernel alloc/budget + toolchain lint (in-process forms) green; suite 168/168. Full-pipeline differential a1/a4 exact vs oracle (minus driver NOTE). Query-command parity tracked in G5 (type_names already produced). |
| G4 | `backend-cgen-goose` | **complete** 2026-12-31 | MLIR + C17 emitter ported (`mlir.goose`/`cgen.goose`). Three leftover bugs fixed: (1) recursive-enum stack overflow — root cause was `layout_rec` in `ty.goose` expanding recursive nominal payloads forever (not `prune_ty`); cycle guard via `Cx.layout_stack` treats recursive references as pointer-sized, matching codegen pointer-wrapping (Rust oracle itself still crashes on these inputs — Goose diverges correctly, cf. `datastructures.hapl`); (2) for-loop iter/idx lets moved out of the loop body in `lower_for_tail`; (3) literal `\n` separators in `drop_field_stmts` fixed (asm-string `\n` kept). Plus Windows determinism fix: `file_stem_text` now splits on `\` too. `diff_codegen.py` ALL PASS on Windows/gcc (sanitize probe-skip when ASan/UBSan absent; checked-helper case compile-only; `-lws2_32` on Windows); Goose suite 168/168 (`compiler/tests-goose/frontend_test.goose`, run with CWD=`compiler/tests-goose/`); a1 + freestanding emit-c content-identical to oracle goldens (CRLF-normalized; goldens carry CRLF from a Windows checkout). |
| G5 | `driver-toolchain-lsp-goose` | **complete** 2026-12-31 | Loader (`loader.goose`: BFS multi-module loading, std-root discovery via `$HAPL_STDPATH`/CWD/exe-relative, normalized-path dedup, `stem::name` collision qualification) closes the 3 G2 divergences — real `check` on a2/a3 now matches oracle exactly; `frontend-check` shim remains single-file by design. `research/goose-rewrite/diff-loader.log` proves all four full-driver closure outcomes against the captured oracle baselines: a2 retains the same `MODULE_PRIVATE EmptyError`, a3 the same `IMPORT_NOT_FOUND IoError`, while `examples/resources.hapl` and `kernel-freestanding.hapl` have no frontend errors. Historical shim-only differences are labeled `EXPECTED-SHIM-ONLY` in `diff-frontend.log`, not open G5 divergences. For `examples/datastructures.hapl`, no Rust oracle golden exists because frozen oracle `d074c51` aborts with stack overflow during emit-c; `oracle-datastructures-crash.log` captures the reproduction, and Goose's successful 9-file emit tree is checked by `diff_goldens.py` as a documented non-comparable divergence. Six other corpus inputs have no oracle C bytes because Rust `emit-c` rejects them (`a2` module-private, `a3` import-not-found, `b1`–`b4` parse errors); the golden log now labels each `[NO-ORACLE-EMIT]` with import list and diagnostic instead of treating them as unexplained skips. After temporarily building the frozen pre-G7 Rust oracle from commit `d074c51` in an external worktree, the required `python research/goose-rewrite/diff_codegen.py && python research/goose-rewrite/diff_frontend.py` command ran locally and exited 0 for both scripts. Spawn shim (`compiler/src/spawn_shim.c`, sole new hand-written C; argv-blob fork/execvp POSIX, CreateProcess+quoting Windows, stdio redirects, fixed via inheritable handles) wired via `main.build`. Full driver in `main.goose`: check (NOTE_CODEGEN_AVAILABLE, --json), emit-c, build (profiles/cc/cl/sanitize/freestanding/nostdlib), run, test (discovery+text/JSON), new/init, fmt (in-place/--check), query (type/symbols/definition/references/contract/context/stack/unsafe), explain (full table), fix (dry-run/safe/all), doc (HTML), lint (+--deny-warnings), clean, lsp (stdio JSON-RPC: diagnostics/hover/definition/references over a minimal JSON parser in `lsp.goose`; UTF-16 cols incl. the oracle's off-by-one range quirk replicated). Tier-3 SMT execution wired (`smt_run_solver` via spawn; $Z3/-smt2 -in; absence/failure preserves UNKNOWN) — verified vs oracle with a fake `unsat` solver. Also fixed en route: closure typedef extra `}`, closure-call env parens, `layout_rec` CT_PARAM self-substitution cycle (std/result.hapl), double-indent in MK_CHECK/MK_DROP, Windows stem splitting on `\\`. Evidence: Goose suite 168/168; `diff_codegen.py` ALL PASS; `diff_goldens.py` 34/34 golden-backed emit-c cases identical (CRLF/span-normalized), one explicit `KNOWN-ORACLE-CRASH` divergence for datastructures (Rust emit-c aborts before producing goldens; evidence in `research/goose-rewrite/oracle-datastructures-crash.log`), and six individually labeled oracle-rejected cases with no C bytes (a2/a3/b1–b4); the checked-in `research/goose-rewrite/diff-goldens.log` explicitly records each case's `std-imports=[...]` and matched output-file count, including 20 direct std-import cases (`examples/cli-grep`, `config-tool`, `domain-model`, `ffi-demo`, `httpd`, `interpreter`, `json-tool`, `kernel-freestanding`, `resources`, `compiler/std/{alloc,collections,format,fs,json,net,path,process,testing}`, `spec/corpus/a4-cli-app`, `examples/multi/src/main`). `diff_frontend.py` ALL PASS vs oracle built from this tree; `driver_e2e.py` ALL PASS (23 checks: toolchain lifecycle, fix, stdlib fs/collections/env, freestanding, datastructures no-crash, multi-module same-name, deep-nesting/garbage hardening, LSP smoke). Makefile switched to goose (`make build/test`). Test-port justifications: Rust `tests/kernel.rs` micro-tests are covered where driver-visible (freestanding example compiles+runs via diff_codegen/driver_e2e; kernel-freestanding emit-c goldens-identical; stack/handle budget checks remain in the 168-check in-process suite: alloc_clauses/resource_budgets) — remaining kernel.rs ABI-harness cases are not individually ported (they test the Rust harness helpers, not the Goose compiler surface); `tests/hardening.rs` driver-level cases are in driver_e2e (deep nesting/garbage/datastructures) and diff_codegen (sanitizer probe-skip — no ASan on this Windows host; sanitizer case runs on hosts with libasan). Known deviations (documented): no getcwd in Goose stdlib, so project roots are textual (`./src/...` paths in messages; `init` prints `.` and names the project `hapl-app`); `cc` discovery probes cc/gcc/clang; SMT-LIB interval bound rendering has a pre-existing overflow in negated bounds (also present in Rust translation? — bounds text identical to oracle on tested cases, real-solver runs unverified without z3 on this host). |
| G6 | `memory-bounds-harness` | **complete** 2026-12-31 | `benchmarks/run_memory_harness.py` timeout+RSS-capped runs incl. pathological inputs and `datastructures.hapl` via binary; 45/45 within 30s/512MB, max measured peak 71.6MB; raw `benchmarks/results/memory-harness.{json,md}` on disk. |
| G7 | `release-0-2-0` | **complete** 2026-12-31 | Rust removed from `compiler/` (`src/*.rs`, `Cargo.toml/lock`, `tests/*.rs` deleted; survives in git history + v0.1.x tags; OCaml legacy kept reference-only per ADR-0015). Version 0.2.0 (`haplc --version`, LSP serverInfo). CI replaced: `.github/workflows/goose.yml` installs pinned Goose v2026.6 from aardappel/goose releases with SHA256SUMS verification, builds/tests on ubuntu/macos/windows, and on `v*` tags packages `{haplc, std/, runtime/}` archives per platform, smoke-runs the Linux package in-job, and uploads to the GitHub Release. Docs synced (README, compiler/README, AGENTS.md build/architecture/verification, and docs site index/getting-started/hello-world/roadmap/ecosystem/kernel). VitePress build attempted but unverified locally because dependencies are not installed (`vitepress` command missing). Grep clean: no `.rs`/Cargo in tree; hand-written C only in `compiler/runtime/` + `compiler/src/spawn_shim.c` (goldens/spike artifacts excluded). Pre-release verification: Goose suite 168/168, diff_codegen ALL PASS, diff_goldens 34/34, driver_e2e ALL PASS, memory harness 45/45 (max 71.6MB), temp-project new→run smoke with the 0.2.0 binary. Platform honesty: Linux/macOS/Windows release binaries built by CI; Linux package smoke-run passed in the successful tag workflow. Release published at https://github.com/ddawnlll/hapl/releases/tag/v0.2.0 with Linux x64, macOS arm64, and Windows x64 archives plus GitHub-generated source archives; all six CI jobs passed in run 52963159009. Post-audit verification follow-up: `diff_codegen.py` executes `conformance_min_of_builtin_and_custom` through the G5 loader (`2\n2\n`); `.github/workflows/goose.yml` runs `diff_loader.py`, `diff_codegen.py`, `diff_goldens.py`, and `driver_e2e.py` cross-platform, plus the dedicated exact-command `oracle-differential` job; run 53113193448 passed on Ubuntu/macOS/Windows; its uploaded differential logs were downloaded and checked into the repo. Each platform logged the conformance PASS, `diff_codegen: ALL PASS`, `diff_goldens: 34/34 identical`, and `driver_e2e: ALL PASS`. `research/goose-rewrite/diff-codegen.log` has the PASS result (no obsolete `[SKIP-LOADER]`); `research/goose-rewrite/diff-goldens.log` explicitly labels std-imports and the identical output-file count for every passing case, and names the datastructures oracle crash rather than silently skipping it. The exact published Linux archive was downloaded from the v0.2.0 GitHub Release and smoke-run on Ubuntu in run 53113651129; its uploaded log is checked in as `research/goose-rewrite/release-asset-smoke-v0.2.0.log` (`haplc 0.2.0`, `published release smoke ok`). Live GitHub API metadata and downloaded-asset SHA256/size checks are archived in `research/goose-rewrite/release-v0.2.0-verification.md` and `release-v0.2.0-api.json` (public API: release ID 505321626, published, not draft/prerelease; Linux/macOS/Windows assets match API hashes; source archive links included). Goose suite evidence is checked in as `research/goose-rewrite/goose-suite-ci.log` (`frontend_test: 168/168 checks passed`), captured from successful cross-platform run 53116381583; that run also passed diff_loader, conformance, diff_codegen, diff_goldens, and driver_e2e on all three OSes. Its uploaded logs are checked in; `diff_goldens.log` now reports one documented oracle crash plus six oracle-rejected inputs with no C bytes, not silent skips. `diff_frontend.py` remains verified in its tracked log (`ALL PASS`); its `EXPECTED-SHIM-ONLY` differences refer only to the intentionally single-file `frontend-check` dev shim. `diff-loader.log` is the post-G5 real-driver evidence and reports all four outcomes `ALL PASS`. The required Python verification command was rerun locally after installing Python 3.15.3 and building oracle commit `d074c51` in a temporary worktree: both `diff_codegen.py` and `diff_frontend.py` exited 0. It is also now a dedicated `oracle-differential` CI job, which builds that frozen oracle in an external temporary worktree and runs the literal required command; successful run `53117022494` uploaded logs, checked in as `diff-codegen.log` and `diff-frontend.log`. Codegen sanitizer checks were probed and correctly skipped locally because ASan/UBSan are unavailable. `diff_goldens.py` and `diff_loader.py` also exited 0 locally; the golden report explicitly separates 34 byte-identical trees from 1 Rust stack-overflow divergence and 6 inputs where Rust emits no C bytes. |

## Key audit findings driving the redesign

Full detail: `research/audit-current-state.md`. Headlines:

- Semantic-type guarantee is void on the `typecheck.ml` path (`underlying()` stripping
  makes Celsius ≡ Fahrenheit). Inference silently fails open via `TUnknown`.
- Contracts: no constant evaluation, no disproven state, docs over-promise.
- Features silently dropped as `TODO` comments in lowering (external, bidirectional).
- Recorded Docker build in-tree is **red** (Menhir conflicts in Zig grammar); HEAD
  build status unverified locally.
- 31/106 docs pages are empty; ≥5 different `main` idioms across examples.
- No build/test CI anywhere; `dune-project` still template placeholders.

## Verification log

| Date | Check | Result |
|---|---|---|
| 2026-12-31 | Goose rewrite G4 completion: recursive-enum layout cycle guard, for-loop prelude placement, drop-helper newline escapes, Windows stem determinism; Goose suite 168/168; `diff_codegen.py` ALL PASS (sanitize probe-skip on this host); a1/freestanding emit-c CRLF-normalized byte-identical to goldens | **Pass** — see G4 ledger row. Rust oracle crashes on recursive-enum inputs (pre-existing); Goose handles them. |
|---|---|---|
| 2026-12-29 | Repo inventory: file/commit counts, remotes, branches, subtree sync | Verified by command output in session; recorded in audit §1 |
| 2026-12-29 | Legacy compiler build/test | **Not run** — no ocaml/dune/docker in env (audit §7). Last in-tree build log (`build_output.txt`) shows failure. |
| 2026-12-29 | Research slices (5) | Complete; notes in `research/` with Sources sections; synthesised in `research/synthesis.md`; ADRs in `rfcs/` |
| 2026-12-29 | Rust toolchain | `rustc 1.101.0`, cargo, rustfmt, clippy installed (rustup, minimal profile) |
| 2026-12-29 | Rust skeleton `cargo test` / `fmt --check` / `clippy -D warnings` | **Pass** — 9/9 unit tests; JSON output validated with python `json.load` (schema 1, code `HAPL_INTERNAL_FRONTEND_NOT_IMPLEMENTED`); IO-error JSON for missing file verified |
| 2026-12-29 | Spec v0.1 + corpus cross-check | Grammar ↔ corpus inconsistencies found & fixed (contract-clause placement, `?` on non-Result); corpus measured A=718w/181l vs B=482w/135l in `spec/candidate-evaluation.md` |
| 2026-12-29 | Rust frontend `cargo test` (25 tests) + clippy/fmt | **Pass** — Syntax-A corpus a1–a4 lex/parse/resolve clean via tests and CLI (`check --json` validated); invalid sources produce coded diagnostics, prefix-fuzz no panic; bad-file exit=1, clean-file exit=0 with honest not-implemented warning |

## Next actions (in order)

1. ~~Collect + synthesise research; write ADRs~~ — done 2026-12-29 (task 1 complete).
2. ~~Install Rust; scaffold Cargo skeleton + CI~~ — done 2026-12-29 (task 3 skeleton).
3. ~~Task 2 spec v0.1 + candidate corpus~~ — done 2026-12-29 (Syntax A adopted).
4. ~~Task 3 frontend~~ — done 2026-12-29 (25 tests pass).
5. ~~Task 4 type system + contracts Tier 0/1 + HLIR~~ — done 2026-12-29 (44 tests pass total).
6. Task 5: memory analysis over HLIR (DefIds, liveness/move-copy, region escape, `inout`
   disjointness) with compile-pass/fail tests driven by corpus a3.
7. ~~Task 6 C backend + runtime~~ — done 2026-12-29 (75 tests pass total). Legacy move deferred to multi-module support (task 8).
8. Task 7: standard library in HAPL + validation programs (task 9) as its driver.

| 2026-12-29 | Hardening: mutation fuzz (300 iters), depth guard, differential cc/clang/gcc × O0/O2, sanitizer parity, generated-expression property | **Pass** — fuzz found depth-underflow panic (fixed); all suites green |
| 2026-12-29 | VS Code extension `tsc -p ./` | **Pass** (node_modules/out gitignored; compiled output verified then cleaned) |
| 2026-12-29 | Independent-developer walkthrough (new → fmt --check → build → run → test) in fresh temp dir | **Pass** manually + automated in tests/toolchain.rs |
| 2026-12-29 | Remote CI (GitHub Actions incl. windows-latest) | **Not run** — pushing requires owner authorization; workflow is defined and locally equivalent checks pass |

## Known limitations (v0.1) — honest list

- Modules: cross-file `pub`/`.raw` privacy is enforced, C output is
  per-module files under one common header, and same-named top-level
  declarations in different modules are qualified per module by the
  loader (`stem::name`); importing the same bound name from two modules
  remains an ambiguous-import error.
- Drop glue is conservative: only fresh-owned, never-transferred
  locals are freed at scope exit; transferred/copied values"
  leak-safe (documented in spec §5).
- Interface conformances are implemented (`conforms` + `methods`,
  builtin primitive `compare`); methods on generic types are instantiated
  per concrete type in MLIR.
- Vec literals (`vec![...]`) and the Iterator protocol (`VecIter`,
  `count_iter`) are implemented; Vec operations are index/length/push/pop.
- Contracts: Tier 3 (SMT) is implemented as opt-in `--verify-smt`
  (external solver, UNKNOWN preserved without one); float intervals
  are f64-based.
- Formatter relocates in-expression comments to statement boundaries.
- LSP: temp-file mirror (relative imports approximate), name-based
  definition lookup; positions are UTF-16-correct.
- MSVC `cl` build path exists but is untested locally; remote CI not
  run (no push authorization). Legacy docs pages remain historical.

## Decision log

| ADR | Decision | Status |
|---|---|---|
| 0001 | Compiler implementation language: Rust (user constraint) | Settled by goal contract |
| 0002 | Primary backend: portable C11/C17, native via cc/clang/gcc/msvc (user constraint) | Settled by goal contract; C11-vs-C17 detail pending `research/c-backend.md` |
| 0003 | Parser technology & declaration syntax | **Decided 2026-12-29**: hand-written recursive descent + Pratt (ADR-0001, Syntax A); implemented task 3 |
| 0004 | Semantic-type model (nominal + validated construction + operator table) | Accepted in spec §3; implementation = task 4 |
| 0005 | Contract verification tiers (const-fold/intervals first; solver optional) | Accepted in spec §4; implementation = task 4 |
| 0006 | Memory model | Accepted in spec §5; implementation = task 5 |
| 0007 | Repository layout (Rust under `compiler/`, legacy under `compiler/legacy/ocaml/`) | **Adopted**: Rust workspace live under `compiler/`; legacy move still pending task 6 milestone |
| 0015 | Compiler implementation language: Goose v2026.6, full parity, replace-in-place (`rfcs/0015-goose-implementation-language.md`) | **Accepted** 2026-12-30 (owner-confirmed goal `mya8pt5b-5s07vr`); supersedes 0001 | Spike-verified: extern/sidecar C, spawn shim, `recursive fn` + §7.8 patterns, JSON/dictionary primitives (`experiments/goose-spike/`) |

## Blockers & open questions

- Rust toolchain absent locally — install is next-action #2; not a goal blocker (brew/rustup available).
- Legacy build status unknown (no OCaml/Docker). If a legacy oracle is needed, prefer
  Docker image from `compiler/Dockerfile` once Docker is available; otherwise treat legacy
  as reference-only.
- GitHub/Codeberg issue & PR state not yet inspected (no local data).
- Untracked nested clone `hapl/` in worktree: left untouched; do not commit.

## Verification log (additions 2026-12-29, post-auditor-rework)

- Vec literals + Iterator protocol (`da4d5d4`): `vec![...]` end-to-end
  (parser/checker/memory/HLIR/MLIR/C with generated from-array helpers);
  generic-method MLIR instantiation; bound-argument propagation
  (`BoundList`, conformance stores interface args). Manual native runs:
  vec-literal program outputs 3/42/0/c exit 0; map_slice sums 45;
  `VecIter.next()` first value 10; `count_iter` 3; combined iterator
  program 45/3/exhausted exit 0.
- Full suite at `0e249d9`: `cargo test` exit 0, 118 tests pass across
  9 suites; `cargo fmt --check` clean; `cargo clippy` zero warnings.
- LSP real-path preference (`6c49a08`): when buffer contents equal the
  on-disk file the real path is analysed (multi-module resolution
  preserved); otherwise a mirror temp file is used.
- Agent eval persisted (`51f1b24`): `agent_eval/results/results.md`
  golden-ceiling self-test, 8/8 tasks repaired. Explicitly ceiling
  mode (golden patches), not external-model performance.
- Spec sync (`5e05b29`, `0e249d9`): section bodies now match headers;
  `vec_lit` grammar production added; loader header corrected.
- Windows: `windows_cross_compile_produces_pe_executable` passes
  (mingw-w64 cross-compile + link, MZ/PE signatures asserted;
  hardening suite 6/6). Wine execution BLOCKED: Homebrew
  `wine-stable`/`wine@staging` casks are disabled (Gatekeeper check,
  disabled 2026-09-01); install was attempted and refused. Native MSVC
  (`cl`) execution and the remote GitHub Actions CI run remain
  UNVERIFIED — no push/release authorization exists; the workflow is
  present at `.github/workflows/rust.yml`. Direct WineHQ macOS pkg route
  also unavailable here (no arm64 pkg in the WineHQ pool listing and no
  passwordless sudo for pkg installation).

- Merged-namespace rework (2026-12-29, post-auditor-rejection #3):
  loader `qualify_collisions` renames colliding top-level declarations
  and in-file references per module (shadowing-aware AST walk);
  automated tests `vec_literals_end_to_end`,
  `iterator_protocol_end_to_end`, `vec_iter_next_yields_elements_in_order`,
  `multi_module_same_helper_names_coexist` added to the suite. Spec
  §6.1/README/PLAN limitation texts updated to match. Windows native
  MSVC execution and remote CI remain unverified (no push authorization;
  Wine unavailable — see entry above); drop glue remains conservative
  by design (spec §5).
- Post-rejection-#4 rework (2026-12-29): drop glue extended — print-family
  arguments and arguments to runtime `hapl_*` externs (except
  `hapl_thread_spawn`, which retains its env) are read-but-not-retained
  and no longer count as transfers, so fresh-owned locals used only
  that way are freed at scope exit; transfers into returns/aggregates/
  closures/arbitrary callees remain leak-safe (spec §5 updated).
  Runtime additions: `hapl_sleep_ms`, `hapl_thread_yield`,
  `hapl_thread_self`, `hapl_exit_app`, `hapl_cwd` (hosted + freestanding
  traps/no-ops) with std wrappers in thread/time/process. Unicode case
  mapping in `hapl_str_case`: ASCII + Latin-1 supplement + Latin
  Extended-A same-byte-length mappings only (ß/ſ/İ length-changing
  mappings pass through unchanged), exposed as `to_upper`/`to_lower`.
  Winsock include-order fix keeps the mingw PE test green. New tests:
  `unicode_case_mapping_latin`, `expanded_thread_time_process_helpers`,
  `exit_with_compiles_clean`, `printed_owned_strings_stay_valid`
  (stdlib suite now 18; total 126 tests pass, fmt/clippy clean).
  Agent eval: real external run via `agent_eval/pi_agent.sh` (pi CLI,
  print mode) — 3/8 tasks repaired first-attempt (gen-wordcount,
  semantic-mismatch, typo-name); raw results in
  `agent_eval/results/results.md` (ceiling mode reproducible with
  `--self-test`). Windows native execution still unverified: Wine pkg
  URLs 404 (x86_64/arm64/osx64 variants), no Rosetta, no passwordless
  sudo; MSVC `cl` path untested; remote CI unpushed (no authorization).
- Post-rejection-#5 rework (2026-12-29): drop glue extended further in
  MLIR — reassigning a fresh-owned local frees its previous buffer after
  the new value is evaluated (self-assign is a no-op, avoiding
  -Wself-assign in generated C), and a fresh-owned local whose only use
  is as an argument to a top-level function whose parameter provably
  does not escape (conservative AST fixpoint over the call graph:
  returns/stores/captures/unknown-callee passes escape) is freed right
  after the call. Aliasing transfers (returns, aggregates, closures,
  escaping parameters) remain leak-safe by design; spec §5.2 updated,
  §5.5 allocator-trap behaviour is now the normative text. Unicode case
  mapping is now fully variable-length (ß→SS, ſ→S, ı→I, İ→i̇) instead of
  passing length-changing mappings through unchanged. CLI: legacy-OCaml
  help text corrected (compiler/legacy/ocaml/) and `fix --safe` accepted
  (spec §7 syntax now implemented; default-safe semantics explicit).
- Goose rewrite G2 frontend (2026-12-30): lexer/parser/resolver/formatter
  ported to Goose (`compiler/src/haplc/`, dev shim in
  `compiler/src/main.goose`); ported span/interner/lexer/diagnostic/
  frontend tests 98/98 (`compiler/tests-goose/frontend_test.goose`);
  differential vs frozen oracle: fmt byte-identical on 37 files
  (corpus a1-a4 + stdlib + examples), frontend JSON subsets identical
  modulo 3 asserted loader-absence divergences (close in G5) and the
  datastructures oracle-crash divergence (`research/goose-rewrite/
  diff-frontend.log`); fmt idempotence verified corpus+stdlib. No Rust
  files changed (cargo suite unaffected).
- Goose rewrite G3 semantics (2026-12-30): checker contracts HLIR
  memory allocfree stackuse lint ported (`compiler/src/haplc/`);
  ported typecheck/memory/alloc/budget/lint tests green (suite
  168/168); shim `check` runs the full gated pipeline;
  a1/a4 full-check JSON matches oracle exactly modulo the
  `HAPL_NOTE_CODEGEN_AVAILABLE` driver note (G5). SMT execution
  deferred to G5 spawn shim (UNKNOWN preserved meanwhile).
  Docs: all 31 zero-byte pages filled with honest current-status content
  (incl. explicit not-implemented pages), hello-world rewritten in
  Syntax A, docs README/logo completed. New tests:
  unicode_case_special_cases, assign_overwrite_rebinds_owned_local,
  last_use_argument_to_non_escaping_callee (129 tests pass, fmt/clippy
  clean, ASan runs of assign/last-use programs clean). Windows native
  execution / MSVC / remote CI remain unverified (blocked: no push
  authorization, Wine routes exhausted, no Rosetta/sudo).
- Goose rewrite task G1 (2026-12-30): baseline `cargo test` at `31fdee4`
  re-run green (155 tests, `research/goose-rewrite/baseline-cargo.log`);
  oracle binary frozen outside tree (`~/hapl-oracle/rust-31fdee4/haplc`,
  sha256 `d8ca9095…f58ec48`); goldens captured for corpus+stdlib+examples
  (41 files, 516 artifacts, `research/goose-rewrite/oracle/manifest.json`);
  reproduced shipped-binary stack-overflow abort on
  `examples/datastructures.hapl` (exit 134, twice) — see
  `research/goose-rewrite/spike-findings.md`. Goose spike
  (`experiments/goose-spike/run_spike.sh` → `spike-results.log`): driver
  skeleton check/emit-c/cc/run pass; sidecar extern to probe C and real
  `hapl_runtime.c` pass; spawn-shim probe pass (production needs
  fork/execvp argv form); `recursive fn` handles 1M-deep nesting;
  growable-across-recursive-call rejected per Goose §7.8 with precise
  error; explicit-stack walk handles 1M; `json::` parse/format +
  `dictionary<u8[:],_>` pass. ADR-0015 accepted (supersedes Rust
  decision). No compiler code changed; `cargo` suite untouched.
