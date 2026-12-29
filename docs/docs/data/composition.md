# Data composition

Composing transformations over data is done with ordinary functions,
the pipe operator `|>`, and the slice combinators in `std/iter`:

```hapl
bind doubled: Vec[Int64] = map_slice(xs, lambda(x: Int64) -> Int64: x * 2)
```

Pipelines desugar to nested calls with identical types, contracts, and
ownership (spec §2); there is no separate stream/transducer machinery
in v1. For step-by-step stateful transforms, a `while` loop over an
index or a `VecIter` (spec §5, `std/iter`) is the idiomatic form.
