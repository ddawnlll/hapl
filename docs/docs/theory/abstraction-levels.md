# Abstraction levels (design note)

HAPL's central idea is that abstraction in this language is
*semantic*, not merely syntactic: an `abstraction` declaration binds a
name to a representation **and** to the operations/well-formedness
rules that representation must obey (spec §1, §3).

Levels, in the current design:

1. Representation types (`Int64`, `String`, structs) — no identity.
2. Semantic (opaque) types — nominal identity, validated construction,
   permitted operations only, `.raw` confined to the defining module.
3. Contracts — `requires`/`ensures`/`invariant` obligations classified
   proven/disproven/unknown (spec §4), never silently dropped.

This page is explanatory; the normative definitions are spec §1 and §3.
