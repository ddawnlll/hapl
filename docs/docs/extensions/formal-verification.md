# Formal verification (contracts)

Contracts are the verification surface (spec §4):

- Tier 0 (malformed): contract expressions are type-checked; malformed
  contracts are errors, never silently dropped.
- Tier 1 (static): constant folding + interval analysis classify each
  obligation as proven / disproven / unknown. Unknown is never
  reported as proven.
- Tier 2 (runtime): checks the static tier could not prove are emitted
  as runtime assertions.
- Tier 3 (experimental, opt-in): `--verify-smt` exports obligations to
  an external QF_LIA solver (`z3` or `$Z3`); timeout or a missing
  solver preserves UNKNOWN.

See `docs/docs/types/contracts.md` for the language-level view and
spec §4 for tiers, policies (`check|error|assume-unknown`), and limits.
