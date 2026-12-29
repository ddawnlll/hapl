# Paradigm

HAPL is a semantics-first, statically checked, native-code language:

- Whole-program static checking: names, types, contracts, memory
  ownership decisions, and exhaustiveness are resolved at compile
  time; what cannot be proven statically is either runtime-checked
  (Tier 2) or explicitly left unknown — never silently assumed.
- No garbage collector and no mandatory runtime services: generated
  C17 links a small runtime (arena/checked arithmetic/strings) or,
  freestanding, a static arena only (spec §5, §8).
- Designed for two readers at once: humans get readable generated C
  and structured diagnostics; agents get machine-readable diagnostics,
  query/fix interfaces, and a spec that states deviations plainly.

The normative statement of the paradigm is spec §1 (identity) — this
page is a tour of it, not a substitute.
