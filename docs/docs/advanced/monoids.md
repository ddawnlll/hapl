# Monoids (concept note)

HAPL v1 has no monoid typeclass and no algebraic law checking. This
page is kept for readers coming from algebraic backgrounds:

- The closest implemented mechanism is interface conformance:
  `conforms Comparable[T]` with `methods { ... }` checked at generic
  call sites (spec §3.2), and `conforms` lists on type declarations.
- Associativity/identity laws, if a program depends on them, belong in
  `requires`/`ensures` contracts (spec §4), not in the type system.

If a future RFC adds lawful typeclasses, it will be specified there and
this page updated; nothing here is implemented today.
