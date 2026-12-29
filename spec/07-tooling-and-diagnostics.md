# 7. Toolchain, Formatting & Diagnostics

Status: implemented (2026-12-29) — CLI, formatter (idempotent), JSON diagnostics, query/explain/fix/doc, and LSP (UTF-16 positions) ship in the Rust driver; conformance: compiler/tests/toolchain.rs.

## 7.1 CLI surface (target)

```
haplc new <name>        # scaffold project (manifest + hello + test)
haplc init              # init manifest in existing dir
haplc build [--release] [--emit-c <dir>] [--cc <compiler>] [-O level]
haplc run [args…]
haplc check <file> [--json] [--max-diagnostics N] [--policy check|error|assume-unknown]
haplc test [--json]
haplc fmt [--check] <path…>
haplc lint <path…>
haplc fix [--dry-run|--safe] <file>
haplc doc <path…>       # HTML from doc comments
haplc explain <CODE>    # human+JSON explanation of a diagnostic code
haplc query type|hover|definition|references|contract <file>:<byte>
haplc clean
haplc lsp               # language server (stdio)
haplc version           # ≡ --version
```

Project manifest (`hapl.toml`): name, version, edition, entry module, profiles
(dev/release with contract policy + opt level), path dependencies only in v1
(no registry). Lockfile (`hapl.lock`) records resolved path-dependency revisions
for reproducibility; vendoring is the v1 distribution story.

## 7.1a Compiler intrinsics (implemented)

A small set of names are intrinsics with compiler-known signatures,
independent of any single module declaration: `println`/`print`
(Display-polymorphic: accepts any Display-able argument, rendering via
`to_string`) and `args` (returns `Vec[String]`). The standard library
declares typed wrappers for them (`std/io`, `std/env`); the checker and
backend treat the names consistently whether or not the wrapper is
imported. Arrays coerce to slices at call/return/bind boundaries
(`[T; N]` → `[T]`), per §5.6.

## 7.2 Formatter (canonical, normative rules)

- Indent: 4 spaces. Braces on the declaration line. Max line width 100 (soft:
  only structural breaks are forced, comments/strings never rewrapped).
- Trailing commas in multi-line lists/fields/arms. No trailing semicolons.
- One blank line between top-level declarations; no other blank-line collapsing
  beyond runs of >1.
- Sugar canonicalisation: `abstraction f of (…)` is rewritten to the `lambda` form.
- The formatter is authoritative: `fmt --check` in CI; formatting is idempotent
  (tested by property: `fmt(fmt(x)) == fmt(x)`), and operates on the AST with
  comment attachment (hence no token-rewriting preprocessor, ADR-0001).

## 7.3 Diagnostics (ADR-0006, implemented shape)

One record; renderers: human text (default), single valid JSON document
(`{"schema":1,"diagnostics":[…]}`), LSP (later, same backend). Fields:
`code` (stable `HAPL_<DOMAIN>_<NAME>`, never reused; assigned from a registry
in this repo), `severity`, `message`, `primary`/`related` spans (UTF-8 bytes +
line/col), `expected`/`found`, `contract{kind,expr,state}`, `fixes[]` with
`confidence ∈ machine-applicable|maybe-correct|unsafe`, capped `children[]`.
Exit code non-zero iff any error-severity diagnostic exists. Agents auto-apply
only `machine-applicable` fixes and must re-check afterwards.

Code registry starts with: `HAPL_IO_READ_FAILED`, `HAPL_CLI_USAGE`,
`HAPL_INTERNAL_FRONTEND_NOT_IMPLEMENTED` (skeleton, to be retired as phases land),
and grows by domain (`HAPL_LEX_…`, `HAPL_PARSE_…`, `HAPL_TYPE_…`,
`HAPL_SEMANTIC_…`, `HAPL_CONTRACT_…`, `HAPL_MEMORY_…`, `HAPL_BACKEND_…`).
Renumbering/reuse is forbidden — codes are forever (agents learn them).

## 7.4 Language server & agent context

LSP maps 1:1 from the query backend (diagnostics, hover=types+contracts,
definition, references, code actions from confident fixes). A compact
project-context export (`haplc context --json`: modules, public signatures,
contracts, dependencies, test list) gives agents semantic context without
re-reading raw sources. No AI service or network is ever required to build,
check, or test HAPL.
