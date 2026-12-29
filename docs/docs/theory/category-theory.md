# Category theory (concept note)

Category-theoretic vocabulary (functors, monads as-effect) is **not**
part of HAPL v1's type system, and this page records that boundary
honestly:

- `Result[T, E]` and `Optional[T]` provide the practical
  error/absence plumbing that monadic style usually motivates, with
  `?` propagation (spec §2) and combinators in `std/result`.
- Composition is ordinary function composition and pipes (spec §2);
  there are no lawful-typeclass constraints checked by the compiler.

Readers may still find the vocabulary useful when reasoning about
`map`/`fold` in `std/iter`, but no categorical laws are claimed or
enforced beyond what contracts state explicitly.
