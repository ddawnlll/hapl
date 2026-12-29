# Algebraic types

Enums with variant payloads, plus the stdlib `Optional[T]` and
`Result[T, E]` (in `std/core`), are the algebraic datatype surface:

- Exhaustive `match` over variants (non-exhaustive matches are
  compile errors), `?` propagation for `Result`/`Optional`
  (spec §2, §3).
- Variant construction via `Type.Variant(...)`; payloads, patterns,
  and nested destructuring follow spec §3.

There are no row types, GADTs, or typeclass-based encoding of ADTs in
v1; generic wrappers such as `Optional[T]` cover the common cases.
