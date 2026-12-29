# Composition

Functions are values (abstractions of lambda types, spec §3.3), so
composition is written directly with lambdas and the pipe operator:

```hapl
bind pair: lambda(x: Int64) -> Int64 = x |> inc |> double
```

where `|>` desugars to nested ordinary calls (spec §2). There is no
separate `compose` combinator in the v1 standard library; composing
named functions is done by wrapping them in a lambda, which keeps
types, contracts, and ownership exactly as for any other call.

Higher-order functions in `std/iter` (`map_slice`, `filter_slice`,
`fold_slice`) are the standard-library form of composition over slices.
