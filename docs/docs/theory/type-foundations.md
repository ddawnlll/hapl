# Type foundations (design note)

The type system combines Hindley-Milner-style inference for the
expression core with rigid nominal semantic types (spec §3):

- Inference computes principal types without ever unfolding opaque
  abstractions to their representations.
- Generics are monomorphised; bounds (`T: Comparable[T]`) are checked
  at instantiation against recorded `conforms` declarations.
- Exhaustiveness of `match` is checked against the enum definition;
  `which` construction is exhaustive while `with` is a partial update
  of an existing value — the pair is the language's checked answer to
  "construct vs. modify".

Normative details (subtyping: none implicit across semantic types;
conversions explicit) are spec §3; this page only motivates them.
