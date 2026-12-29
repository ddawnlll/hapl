# Operator enhancement (custom operators)

Opaque semantic types can declare custom implementations for the
arithmetic/comparison operators in their `operators` block, with
contracts checked at the boundary (spec §3):

```hapl
pub abstraction Money of Int64 opaque operators {
    +: lambda(a: Money, b: Money) -> Money { ... },
}
```

Operators without a custom implementation are generated as checked
operations (overflow traps, never wrapping or UB). The result type of
every operator is the declared semantic type — arithmetic cannot
decay `Money` into a bare `Int64` (see `examples/domain-model.hapl`).
