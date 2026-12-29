# Type inference example

HAPL inference is Hindley-Milner-style principal typing for the
expression core (spec §3.3): binders without annotations get their
types from use sites, and generic functions are monomorphised per
instantiation. Inference never strips nominal identity — a `UserId`
inferred at a use site is still `UserId`, not its `Int64`
representation.

```hapl
bind doubled = vec![1, 2, 3]   // Vec[Int64], inferred
```

Annotations remain available (and required) where the programmer wants
to pin a public signature: top-level abstractions declare their types,
locals may annotate with `bind mut x: T = ...`.
