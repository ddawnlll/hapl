# HAPL Current-State Audit

Date of audit: 2026-12-29 (working tree at `HEAD d973f84`, `main`, 1 commit ahead of `origin/main`).
Method: static inspection of the full tracked tree, git history, compiler sources,
documentation, examples, tests, website, and editor support. The legacy compiler was
**not rebuilt** in this environment (see §7): every behavioural claim below is either
cited to a file/commit or explicitly marked unverified.

---

## 1. Repository inventory (verified)

| Fact | Evidence |
|---|---|
| 326 tracked files; 220 commits, 2025-12-01 … 2026-12-29 (`main` only, no other branches) | `git ls-files \| wc -l`, `git rev-list --count HEAD`, `git branch -a` |
| Monorepo of 4 subtree-published components: `compiler/` (→ Codeberg `dawn_ll/haplc`), `docs/` (→ `holy-apl-docs`), `website/` (→ `holy-apl-website`), `vscode/` (→ `hapl-vscode`); root also pushed to GitHub `ddawnlll/hapl` | `README.md`, `scripts/sync.sh`, `.woodpecker/sync-repos.yml` |
| Two remotes: `origin` = Codeberg, `github` = GitHub. Same `main` on both at `d973f84` except Codeberg lags by the HEAD docs commit | `git remote -v`, `git status` |
| Compiler: OCaml 5.1+ / Dune 3.17 / Menhir / ocamllex, ~11,700 lines of OCaml in `compiler/lib`+`bin`; emits Zig, shells out to Zig 0.15.1 | `compiler/dune-project`, `compiler/Makefile`, `compiler/Dockerfile`, line counts (§3) |
| Docs: VitePress, 106 tracked `.md` files repo-wide, of which **31 are 0 bytes** | `find . -name '*.md' -size 0` |
| Website: React 19 + TypeScript + Vite + Tailwind landing page | `website/package.json` |
| VS Code extension: TextMate grammar + language configuration only; v0.0.1, `engines.vscode ^1.107.0`; **no LSP, no compiler integration** | `vscode/package.json` |
| HAPL stdlib: 13 files, 934 lines total (`compiler/std/`) | `wc -l compiler/std/*.hapl` |
| Examples/tests in HAPL: 49 tracked `.hapl` files | `git ls-files '*.hapl'` |
| **CI builds/tests nothing.** Woodpecker CI only subtree-pushes components on push. There is no `.github/` workflow and no build/test job anywhere | `.woodpecker/sync-repos.yml`; absence of `.github` |
| `dune-project` still contains template placeholders (`username/reponame`, `author@example.com`, `"A short synopsis"`) | `compiler/dune-project` |
| Untracked stray: `hapl/` is a second full clone nested inside the worktree; `.pi/` is goal-tooling state. Neither is tracked; neither should be committed | `git status` |

## 2. The original design intent (what was deliberate)

Recovered from `docs/docs/guide/what-is-holy-apl.md`, `why-abstractive.md`,
`docs/docs/theory/*` (mostly empty — see §5), `docs/docs/hapl_system_prompt_skeleton.md`,
the grammar doc, and the OCaml sources. The intellectual core is real and worth keeping:

1. **Abstraction as universal concept.** "Every computational entity is explicitly an
   abstraction of some real-world or conceptual object"; declarations use
   `abstraction Name of Type which …` / `bind abstraction … / with …` for partial update.
   The meta-paradigm claim: semantic correctness is an axis *orthogonal* to
   imperative/functional/OOP execution models.
2. **Semantic types.** Named types over a representation (`TAbstraction (name, inner)`
   in `compiler/lib/core/sem_ty.ml`), enhancement `25.0 |>> Celsius`, bidirectional
   transforms `Celsius <-> Fahrenheit`, `@`-prefixed builtin semantic types
   (`Optional`, `Result`, `Pinned`, `Trusted`, `Vector`, `Comptime`, `Ptr`, `Slice`
   — registry in `compiler/lib/core/semantic_types.ml`).
3. **Contracts.** `requires` / `ensures` (and `Invariant` in Core IR) on functions and
   types, documented as lambda predicates (`docs/docs/types/contracts.md`); Core IR
   carries `(is_runtime, expr, msg)` triples (`compiler/lib/core/core.ml`).
4. **Composition operators.** A family of pipes: `|>` apply, `<|` reverse-apply,
   `|->` preserve, `|>>` enhance, `|=>` convert, `|>=` mutate, `<->` bidirectional,
   plus reversed variants and assignment spellings `=+` … (`compiler/lib/parser/ast.ml`).
5. **Sets and dependent-ish types.** `Set[T]` closed/open sets with elements,
   `TyMatch`, `Self`, `Self.field`, type-level pipes (`compiler/lib/core/core.ml`) —
   e.g. `compiler/test/general/sets.hapl` models a `Color` whose payload type depends
   on a `colorType` field value. Ambitious; almost certainly the least finished part.
6. **Core IR envelope idea.** Elaboration turns every non-literal into
   `AbsValue { of_type; repr }` and keeps names in binders, not expressions
   (`compiler/lib/core/core.ml`, `elaborate.ml`). This is a genuine design insight:
   a typed-envelope HLIR. It deserves to survive the rewrite in modernised form.
7. **Structured diagnostics intent.** `error[CODE]` + span + expected/found + fix
   suggestions (`compiler/lib/core/diagnostics.ml`, `typecheck.ml`) — the right instinct
   for both humans and agents, currently only for a subset of type errors and text-only.
8. **Systems ambition.** Freestanding VGA kernel in HAPL
   (`compiler/test/kernel/vga_kernel.hapl`), volatile pointers, inline asm docs,
   fixed-width ints down to `u0`/`u1`/`comptime_int` (`lower.ml` maps `Int`→`isize`).
9. **AI-facing documentation intent.** `hapl_system_prompt_skeleton.md` and several
   `prompt.md` pages show the author already wanted a machine-consumable language
   reference. The skeleton is unfinished ("[… Fill in …]" throughout) — a task for the new spec.

## 3. Compiler as it stands (structure)

Pipeline (`compiler/bin/main.ml`, 1,302 lines drives all phases):

```
preprocessor (comment strip #, ###, #d#; macros; operator/unicode normalisation)
→ lexer (ocamllex) → parser (Menhir, 1,035-line grammar + parallel Zig grammar in lib/parser/zig/)
→ elaborate (parsed AST → Core IR, Literal | AbsValue)
→ infer (HM-style, 780 lines) / typecheck (299) / contract analysis (346) / validate (467)
→ lower (Core → HIR, 1,007 lines; contracts → panic checks; pipes desugared)
→ optimize (500) → translate/emit HIR → Zig AST → Zig source → `zig build`
```

Supporting pieces: preprocessor package (~1,100 lines), diagnostics/warnings/errors,
Zig-stdlib binding generator (`lib/gen_bindings/`, scrapes Zig stdlib JSON → OCaml/HAPL
bindings in `lib/bindings/`), a whole parallel **Zig front-end** (`lib/parser/zig/`)
so `.zig` files can be imported — i.e. the compiler contains a second language's
lexer+parser purely to support interop. That complexity is exactly what the
C-backend redesign (task `c-backend-runtime`) removes.

Notable sizes: `lower.ml` 1,007 · `parser.mly` 1,035 · `main.ml` 1,302 · `infer.ml` 780 ·
`elaborate.ml` 565 · `sem_ty.ml` 517 · `ast.ml` 511 lines.

## 4. Where the implementation betrays the intent (compromises & defects)

These are verified in source, not speculation:

1. **Semantic identity leaks through the checker.** `Sem_ty.unify` correctly refuses
   `Celsius` vs `Fahrenheit` (`TAbstraction` names must match), but
   `typecheck.ml`'s `categorize_type` calls `Ty.underlying` first — stripping the
   abstraction name — then compares only coarse categories. `Celsius` and `Fahrenheit`
   are both `CatFloat` ⇒ "compatible". The headline guarantee is void on the
   `check_call` path. Any redesign must make identity-stripping a single, explicit,
   audited operation.
2. **Inference is partial.** `infer.ml`'s `ty_of_core_type` returns `TUnknown` for
   most type forms (`TyMatch`, `TySelf`, `TySelfMember`, `TyPipe`, generics beyond
   tuples, …) and carries TODOs: variant conversion, alias expansion, transform
   functions (`infer.ml:669,678,684,736,742`). `TUnknown` unifies with anything
   (`sem_ty.ml`), so gaps fail silently open.
3. **Contracts barely analyse.** `contract.ml`: `Provable` only for literals/trivial
   constants; constant evaluation is a TODO (`contract.ml:158`); no interval/range
   reasoning; no notion of disproven-by-proof distinct from invalid; `old`/result
   references from the docs (`docs/docs/types/which-with.md` guarantees) do not exist
   in Core IR. Docs promise ("10.0 |> safe_divide … Compile error: violates requires")
   what the analysis cannot deliver.
4. **Features silently dropped in lowering.** External abstractions and bidirectional
   transforms lower to `HirComment "TODO: …"` (`lower.ml:774,883`); struct methods and
   globals likewise in `translate.ml:354,390`; statement-level DCE is TODO
   (`optimize.ml:326`); elaboration emits placeholder `RIdent "()"` (`elaborate.ml:173`).
   Silent drops are the worst failure mode for a "semantic correctness" language.
5. **Stringly-typed, globally-mutable internals.** Names are raw strings everywhere;
   type variables come from a global `ref` counter (`sem_ty.ml`); environments are
   association lists; `pop_scope` admits it does not remove bindings ("would need
   shadow tracking"). No DefIds, no interning, no spans on most Core nodes beyond the
   envelope `loc`.
6. **The recorded build is red.** The tracked `build_output.txt` is a Docker build
   log ending in failure: Menhir warnings "32 states have shift/reduce conflicts …
   71 shift/reduce conflicts were arbitrarily resolved" in the *Zig* grammar, exit 1.
   Whether HEAD builds today is **unverified** (no OCaml/Docker in this environment).
   Two Menhir grammars (HAPL + Zig) with ~100 conflicts is itself a finding: the
   grammar has outgrown LALR resolution by fiat.
7. **Preprocessor does semantic work.** Operator normalisation, shorthand expansion,
   and macro expansion (`lib/preprocessor/`) happen before lexing, so diagnostics and
   formatting cannot faithfully round-trip source — fatal for agent tooling and for a
   canonical formatter. The new design should have no token-rewriting preprocessor
   (comments/strings handled in the lexer; macros, if any, as AST-level `comptime`).

## 5. Documentation & examples: aspirational ≠ implemented

- **31 zero-byte `.md` files**, including all of `theory/` (the paradigm's own
  foundations), `examples/temperature.md`, `future/roadmap.md`, `extensions/formal-verification.md`.
- The published grammar (`docs/docs/reference/syntax-grammar.md`) describes a language
  the parser only partly implements (`loop`, `bind` forms, `forall`, chained
  comparisons, pipe precedence tables that disagree with the EBNF above them).
- **At least five different entry-point idioms** appear across examples:
  `bind abstraction Main -> Unit which lambda args: …`,
  `pub abstraction main of lambda(): …`,
  `abstraction Main of function: | …`,
  `abstraction main of function: | … return`,
  `bind abstraction Main -> Int which match …`. A language cannot have five hellos.
- `compiler/test/general/sets.hapl` matches on `Colors.Orange`, which is not an element
  of the closed `Colors` set it defines — and calls a mock `toString` that returns `"42"`.
  It is a design sketch written in HAPL clothing, not a passing test.
- Stdlib examples lean on Zig (`Mem->copyForwards`, `arr->len`, `for i in 0..len:`,
  `@index arr`) and several files are stubs (`buffer.hapl` is 4 lines; `prelude.hapl`
  uses `(* … *)` comments that the `#`-comment preprocessor does not define).
- `docs/docs/types/contracts.md` and `which-with.md` state guarantees in
  pseudo-formal `ensures forall …` style that no part of the compiler enforces.

Conclusion: the *docs* describe the intended language; the *parser* describes another,
smaller one; the *checker* a third. The rewrite's spec must be generated/checked
against the implementation (task `language-identity-spec`), not written aspirationally.

## 6. What to keep, kill, or re-decide (input to task 2, not yet decided)

**Keep (the identity):** semantic types with explicit construction/conversion;
contracts with a proven/disproven/unknown discipline; `which`-style exhaustive
construction vs `with`-style partial update *as concepts*; pipelines as composition;
match with exhaustiveness; the typed-envelope HLIR idea; structured diagnostics;
freestanding/systems capability; AI-consumable reference + JSON tooling.

**Kill (implementation accidents):** OCaml/Menhir/Zig-grammar/Zig-stdlib-scraping;
the parallel Zig front-end; token-rewriting preprocessor; `u0/i0/comptime_int`
Zig-isms as user types; `@Pinned/@Trusted/@Comptime` as magic `@` types (revisit as
ordinary semantic types/effects if justified); ten pipe spellings and reversed
assignments `=+` (evaluate keeping `|>` plus at most two semantic variants);
`static`/macro defines in the preprocessor.

**Re-decide with evidence (task 1 research + task 2 ADRs):** one declaration syntax
to replace abstraction/bind/function/lambda forms; whether `Set[T]`/dependent
`Self.field` typing survives or is replaced by ordinary ADTs + refinements; memory
model (ownership vs explicit allocators + regions vs value semantics — see
`research/memory-model.md`); contract verification depth (const-fold + intervals
first, solver optional/later); C11 vs C17 (expected: C11 for toolchain reach, C17
superset details in `research/c-backend.md`).

## 7. Environment & verification limits of this audit

- Present locally: `cc`/`clang` (Apple clang 21), `brew`, git. **Absent:** `rustc`/`cargo`,
  `zig`, `ocaml`/`dune`/`opam`, `docker`/`podman`. Installing Rust is a prerequisite
  for task `rust-compiler-frontend`; the legacy compiler could be rebuilt only via
  opam or Docker, both heavyweight — deferred unless a task needs a legacy oracle.
- Therefore: legacy build/test status = **unverified** (last recorded build in-tree
  failed, §4.6). No legacy test was run for this audit; no claim below depends on one.
- Issues/PRs: none visible locally (no `.github/`; history is direct-to-`main` commits).
  Remote issue state was not queried (no network guarantee) — recorded as a gap for
  task `testing-quality-docs-repo` (GitHub/Codeberg parity check).

## 8. Recommended sequencing (feeds PLAN.md)

1. Finish task 1 research synthesis → ADRs for the §6 decisions.
2. Task 2: write the spec *and* a small corpus of candidate-syntax programs; pick syntax
   by writing real programs in it, not by debate.
3. Task 3–6 in a new Rust workspace under `compiler/` (keeps the `haplc` subtree push
   meaningful); move OCaml to `compiler/legacy/ocaml/` with `git mv` only once the Rust
   frontend+backend compile the spec's hello-world corpus — history preserved, no big-bang delete.
4. Stdlib/toolchain (7–8) grow only alongside validation programs (9); tests/CI (10)
   land with the first Rust skeleton, not at the end.
