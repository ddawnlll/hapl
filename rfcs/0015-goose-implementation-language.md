# ADR-0015: Implementation language is Goose (supersedes the Rust decision)

Status: accepted (owner goal confirmation, 2026-12-30, goal
`mya8pt5b-5s07vr`). Supersedes the "compiler implementation language:
Rust" decision recorded in PLAN.md's decision log (ADR-0001 there).
Evidence: `research/goose-rewrite/spike-findings.md` and
`experiments/goose-spike/`.

## Context

The owner reports a run of the Rust compiler consuming >90 GB and
crashing the machine; no repro command/input was available. Independent
evidence in-tree: the shipped Rust binary aborts with a stack overflow
on `examples/datastructures.hapl` via `haplc check` (exit 134,
reproduced twice), while the in-process library test passes — the
failure mode is unbounded growth (recursion/allocation) with no
ceiling on the CLI path. Rust's heap makes such growth machine-fatal
before any guard fires.

Goose (aardappel, v2026.6) has no heap allocator, GC, or destructors:
values live inline on compiler-managed data stacks (2 GB reserved
address space each by default, committed as used), growth is a bump
pointer, and reclaim at scope exit is O(1). Unbounded growth aborts
inside the reserve instead of OOM-killing the machine (a logic loop
still loops — hence the bounded-memory harness in the goal contract,
not blind faith in the memory model).

## Decision

- Rewrite `haplc` in Goose at **full parity** with the Rust compiler:
  every driver command (`check/emit-c/build/new/init/run/test/fmt/
  query/explain/fix/doc/lsp`), every phase, the ported 155-test suite,
  byte-identical generated C vs pre-rewrite oracle goldens. The HAPL
  language (Syntax A spec) and `compiler/std/*.hapl` behavior are
  unchanged.
- **Replace in place:** `compiler/src/*.rs` and `Cargo.toml` are
  removed as the Goose implementation lands; no tagged state contains
  both compilers. Rust survives in git history and the v0.1.x tags. A
  pre-rewrite oracle binary (built at `31fdee4`) is kept outside the
  release tree during development for differential testing only.
- **Hand-written C budget:** `compiler/runtime/` (existing
  `hapl_runtime.c/.h`, unchanged except where Goose FFI requires) plus
  one small spawn shim in `compiler/src/` — Goose's stdlib has no
  subprocess API, and `build`/`run`/`test`/opt-in SMT must invoke
  `cc`/`cl` and user programs. The shim uses fork/execvp-style argv
  execution (no shell string), linked via a Goose `.build` sidecar.
  C emitted by Goose from `.goose` sources and C emitted by haplc for
  HAPL programs are generated artifacts, never hand-written source.
- **Pinned toolchain:** Goose v2026.6 (`goose --version` recorded in
  spike evidence). Upgrades require re-running the full suite and the
  bounded-memory harness.
- All AGENTS.md invariants carry over: rigid nominal identity,
  contract honesty (unknown ≠ proven), diagnostic codes forever,
  deterministic C output, spec-before-claims, raw measurement
  artifacts on disk. No 0.2.0 tag with stubbed commands.

## Consequences

- Goose §7.8 rules shape the port: recursive cycles need
  `recursive fn`; no growable local may be live across a recursive
  call. Patterns: recursion-surviving state in globals / caller-owned
  structs / `slot_pool`/`slice_pool`; results built into
  caller destinations; `return … from f` for deep errors
  (`17_calc` sample pattern). Spike: `recursive fn` descent and
  explicit-stack walks both handle 1M-deep nesting.
- The lexer's interner becomes one owned buffer + `u8[:]` slices as
  `dictionary` keys; JSON (check/query/fix/test/LSP) uses stdlib
  `json::` namespace with caller-owned parse pools.
- Release mechanics authorized by the owner for this goal only: push
  `main`, tag `v0.2.0`, GitHub Release on `github.com/ddawnlll/hapl`
  with source + platform binaries as CI allows. No Codeberg subtree
  sync, no history rewrite. Unbuilt/unrun platforms are labeled
  unverified, never claimed.
- Risks accepted knowingly: whole-program Goose compile behavior at
  ~28k lines is unmeasured until the frontend port; Windows spawn /
  MSVC paths and Goose CI installs are unverified until the release
  task; `os.goose` has no cwd getter (loader may need one more shim
  call — amend this ADR if so).
