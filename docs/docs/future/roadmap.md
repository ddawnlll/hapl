# Roadmap

The living roadmap is `PLAN.md` in the repository root: the task
ledger, decision log, verification log, and known-limitations list.
Headline state (see spec statuses for the normative view):

- Implemented: Goose compiler front-to-back (lex/parse/resolve →
  types/contracts → memory → MLIR → C17), semantic types with rigid
  nominal identity, contract tiers 0–2 (+ opt-in Tier-3 SMT), stdlib,
  formatter/LSP/fix/doc toolchain, validation programs and benchmarks
  with preserved raw results.
- Known limitations: conservative drop glue for aliasing transfers
  (spec §5.2), allocator traps on OOM instead of `AllocError` (§5.5),
  MSVC/native-Windows execution and remote CI unverified.

This page intentionally contains no dates or promises beyond pointing
at `PLAN.md`, which is updated with the work itself.
